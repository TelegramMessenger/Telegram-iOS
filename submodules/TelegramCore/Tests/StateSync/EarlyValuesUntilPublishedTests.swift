import Foundation
import XCTest
import SwiftSignalKit
@testable import TelegramCore

/// `earlyValuesUntilPublished`: the wakeup manager's account list at launch, the primary's hand-off until every account
/// is published.
final class EarlyValuesUntilPublishedTests: XCTestCase {
    private final class Recorder {
        let early = ValuePipe<Int>()
        let published = ValuePipe<Int>()
        private let lock = NSLock()
        private var _values: [Int] = []
        private var disposable: Disposable?

        init() {
            self.disposable = earlyValuesUntilPublished(early: self.early.signal(), published: self.published.signal()).start(next: { [weak self] value in
                guard let self else {
                    return
                }
                self.lock.lock()
                self._values.append(value)
                self.lock.unlock()
            })
        }

        var values: [Int] {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self._values
        }

        deinit {
            self.disposable?.dispose()
        }
    }

    func testAnEarlyValueComesFirstThenThePublishedOnes() {
        let recorder = Recorder()
        recorder.early.putNext(1)
        recorder.published.putNext(2)
        recorder.published.putNext(3)
        XCTAssertEqual(recorder.values, [1, 2, 3])
    }

    func testAnEarlyValueAfterThePublishedOneIsDropped() {
        let recorder = Recorder()
        recorder.published.putNext(2)
        recorder.early.putNext(1)
        XCTAssertEqual(recorder.values, [2])
    }

    func testWithoutAnEarlyValueThePublishedOnesComeAsToday() {
        let recorder = Recorder()
        recorder.published.putNext(2)
        XCTAssertEqual(recorder.values, [2])
    }

    func testEveryPublishedValueFollows() {
        let recorder = Recorder()
        recorder.early.putNext(1)
        recorder.published.putNext(2)
        recorder.early.putNext(5)
        recorder.published.putNext(3)
        XCTAssertEqual(recorder.values, [1, 2, 3])
    }

    /// The app's sources replay their current value on subscribe (Promise-backed): the published one is subscribed
    /// first, so with both already set only the published value comes.
    func testWithReplayingSourcesThePublishedValueWins() {
        let early = Promise<Int>(1)
        let published = Promise<Int>(10)
        var values: [Int] = []
        let disposable = earlyValuesUntilPublished(early: early.get(), published: published.get()).start(next: { values.append($0) })
        early.set(.single(2))
        published.set(.single(11))
        disposable.dispose()
        XCTAssertEqual(values, [10, 11])
    }

    /// The published source's completion completes the result; the early one's does not.
    func testOnlyThePublishedCompletionCompletes() {
        var completed = false
        let early = ValuePipe<Int>()
        let publishedPipe = ValuePipe<Int>()
        let disposable = earlyValuesUntilPublished(early: early.signal() |> take(1), published: publishedPipe.signal() |> take(1)).start(completed: {
            completed = true
        })
        early.putNext(1)
        XCTAssertFalse(completed, "the early source completed")
        publishedPipe.putNext(10)
        XCTAssertTrue(completed)
        disposable.dispose()
    }

    /// Once a published value came, the early source is no longer listened to.
    func testTheEarlySubscriptionEndsAtThePublishedValue() {
        var earlyDisposed = false
        let early = Signal<Int, NoError> { _ in
            return ActionDisposable {
                earlyDisposed = true
            }
        }
        let publishedPipe = ValuePipe<Int>()
        let disposable = earlyValuesUntilPublished(early: early, published: publishedPipe.signal()).start()
        XCTAssertFalse(earlyDisposed)
        publishedPipe.putNext(10)
        XCTAssertTrue(earlyDisposed, "the early source stays subscribed after the published value")
        disposable.dispose()
    }
}
