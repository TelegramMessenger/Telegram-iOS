import Foundation
import XCTest
import SwiftSignalKit
@testable import TelegramCallsUI

// A join whose call kind is unknown asks for it before the call is created (`GroupCallMediaPath.resolvedStreamKind`).
// While it waits nothing else is on screen, so a slow answer shows progress the user can cancel, and a call started
// meanwhile ends the lookup: a late answer must never start a second call.
final class GroupCallKindLookupTests: XCTestCase {
    private final class Progress {
        var shown = 0
        var dismissed = 0
        var cancel: (() -> Void)?

        func show(_ cancel: @escaping () -> Void) -> Disposable {
            self.shown += 1
            self.cancel = cancel
            return ActionDisposable { [weak self] in
                Queue.mainQueue().async {
                    self?.dismissed += 1
                }
            }
        }
    }

    private func wait(_ seconds: Double) {
        let done = self.expectation(description: "waited")
        Queue.mainQueue().after(seconds, {
            done.fulfill()
        })
        self.wait(for: [done], timeout: seconds + 2.0)
    }

    func testAKnownKindStartsAtOnceWithoutProgress() {
        let lookup = GroupCallKindLookup()
        let progress = Progress()
        var result: Bool?
        lookup.start(.single(true), progressDelay: 0.05, showProgress: progress.show, completion: { result = $0 })
        XCTAssertEqual(result, true)
        self.wait(0.15)
        XCTAssertEqual(progress.shown, 0)
    }

    func testASlowAnswerShowsProgressAndTakesItDown() {
        let lookup = GroupCallKindLookup()
        let progress = Progress()
        let answer = Promise<Bool>()
        var result: Bool?
        lookup.start(answer.get() |> take(1), progressDelay: 0.05, showProgress: progress.show, completion: { result = $0 })
        self.wait(0.15)
        XCTAssertEqual(progress.shown, 1)
        XCTAssertNil(result)
        answer.set(.single(false))
        self.wait(0.05)
        XCTAssertEqual(result, false)
        XCTAssertEqual(progress.dismissed, 1)
    }

    func testAnotherCallStartingEndsTheLookup() {
        let lookup = GroupCallKindLookup()
        let progress = Progress()
        let answer = Promise<Bool>()
        var result: Bool?
        lookup.start(answer.get() |> take(1), progressDelay: 0.05, showProgress: progress.show, completion: { result = $0 })
        self.wait(0.15)
        lookup.cancel()
        answer.set(.single(true))
        self.wait(0.05)
        XCTAssertNil(result)
        XCTAssertEqual(progress.dismissed, 1)
    }

    func testCancellingBeforeTheProgressShowsNoProgress() {
        let lookup = GroupCallKindLookup()
        let progress = Progress()
        let answer = Promise<Bool>()
        var result: Bool?
        lookup.start(answer.get() |> take(1), progressDelay: 0.05, showProgress: progress.show, completion: { result = $0 })
        lookup.cancel()
        self.wait(0.15)
        answer.set(.single(true))
        self.wait(0.05)
        XCTAssertNil(result)
        XCTAssertEqual(progress.shown, 0)
    }

    func testTheProgressCancelsTheJoin() {
        let lookup = GroupCallKindLookup()
        let progress = Progress()
        let answer = Promise<Bool>()
        var result: Bool?
        lookup.start(answer.get() |> take(1), progressDelay: 0.05, showProgress: progress.show, completion: { result = $0 })
        self.wait(0.15)
        progress.cancel?()
        answer.set(.single(true))
        self.wait(0.05)
        XCTAssertNil(result)
        XCTAssertEqual(progress.dismissed, 1)
    }
}
