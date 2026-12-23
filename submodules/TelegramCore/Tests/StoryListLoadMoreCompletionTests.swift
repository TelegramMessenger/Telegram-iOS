import Foundation
import XCTest
import SwiftSignalKit
@testable import TelegramCore

/// A story list's `loadMore` with nothing left to load (`storyListCompleteLoadMoreWithNothingToLoad`), issue #239. The
/// profile's story grid asks for the next page again from the completion of the last one (`SparseItemGrid`'s
/// `maybeLoadHoleAnchor`), while its items still hold the hole the last page closed: the list's state reaches the grid a
/// queue hop later. The lists run on the main queue, where SwiftSignalKit's dispatch is inline, so a completion run
/// inside the call recursed through `loadMore` until the stack overflowed (scrolling to the end of the stories archive).
final class StoryListLoadMoreCompletionTests: XCTestCase {
    func testTheCompletionRunsAfterTheCallReturns() {
        var completed = false
        storyListCompleteLoadMoreWithNothingToLoad(queue: .mainQueue(), completion: {
            completed = true
        })
        XCTAssertFalse(completed, "the completion ran inside the call")

        let drained = self.expectation(description: "main queue turn")
        Queue.mainQueue().justDispatch {
            drained.fulfill()
        }
        self.wait(for: [drained], timeout: 5.0)
        XCTAssertTrue(completed, "the completion never ran")
    }

    /// The grid against a list whose last page has loaded: every completion asks again at once.
    func testAskingAgainFromTheCompletionDoesNotRecurse() {
        let requestCount = 500
        var requests = 0
        var depth = 0
        var maxDepth = 0
        let finished = self.expectation(description: "every request completed")

        func request() {
            requests += 1
            if requests == requestCount {
                finished.fulfill()
                return
            }
            depth += 1
            maxDepth = max(maxDepth, depth)
            storyListCompleteLoadMoreWithNothingToLoad(queue: .mainQueue(), completion: {
                request()
            })
            depth -= 1
        }
        request()

        self.wait(for: [finished], timeout: 10.0)
        XCTAssertEqual(maxDepth, 1, "each request ran inside the previous one's call, \(maxDepth) deep")
    }
}
