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
}
