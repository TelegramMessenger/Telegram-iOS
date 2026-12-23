import XCTest
import UIKit
import CoreList
@testable import ChatHistoryListViewBackend

/// `scrollEnabled` on the CoreList backend: a top-down history (a profile tab's embedded chat, Saved or Polls) takes it as
/// its engine's wish, which the profile's lock and the scroll chain read; the rotated chat leaves its engine alone, as
/// before. Every write of `false` halts the engine, so the wish is written on a change only.
final class CoreListChatHistoryScrollEnabledTests: XCTestCase {
    func testATopDownHistoryTakesScrollEnabledAsTheEnginesWish() throws {
        let backend = makeCoreListChatHistoryBackend(rotated: false)
        let engine = try XCTUnwrap(backend.scrollEngine)
        XCTAssertTrue(engine.isScrollEnabled, "precondition")
        backend.scrollEnabled = false
        XCTAssertFalse(engine.isScrollEnabled)
        backend.scrollEnabled = true
        XCTAssertTrue(engine.isScrollEnabled)
    }

    func testTheRotatedHistoryLeavesItsEngineAlone() throws {
        let backend = makeCoreListChatHistoryBackend(rotated: true)
        let engine = try XCTUnwrap(backend.scrollEngine)
        backend.scrollEnabled = false
        XCTAssertTrue(engine.isScrollEnabled)
    }

    func testTheWishIsWrittenOnAChangeOnly() throws {
        let backend = makeCoreListChatHistoryBackend(rotated: false)
        let engine = try XCTUnwrap(backend.scrollEngine)
        backend.scrollEnabled = false
        engine.setEdges(min: 0, max: 1000)
        engine.play(.scroll(target: 300))
        XCTAssertTrue(engine.isMoving, "non-vacuity: a programmatic scroll plays")
        backend.scrollEnabled = false
        XCTAssertTrue(engine.isMoving, "an unchanged wish halted the engine")
    }
}
