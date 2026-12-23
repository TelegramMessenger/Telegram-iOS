import Foundation
import XCTest
import SwiftSignalKit
@testable import TelegramCore

/// `retryingOnError` keeps one attempt subscribed whatever the number of failures: a retry that nested the next attempt
/// inside the last one's `catch` overflowed a 512 KB dispatch thread's stack when a few hundred deep was disposed
/// (`managedForumTopicListHoles`).
final class RetryingOnErrorTests: XCTestCase {
    /// A signal that fails `failing` times, then completes; `attempts` counts its subscriptions. It ends on `endsOn`, or
    /// before its start returns without one.
    private func flakySignal(failing: Int, attempts: Atomic<Int>, endsOn: Queue? = nil) -> Signal<Never, Int> {
        return Signal { subscriber in
            let attempt = attempts.modify { $0 + 1 }
            let end = {
                if attempt <= failing {
                    subscriber.putError(attempt)
                } else {
                    subscriber.putCompletion()
                }
            }
            if let endsOn {
                endsOn.queue.async(execute: end)
            } else {
                end()
            }
            return EmptyDisposable
        }
    }

    /// Runs `f` on a thread with a dispatch worker thread's stack, 512 KB, and waits for it.
    private func onDispatchSizedStack(_ f: @escaping () -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            f()
            done.signal()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        return done.wait(timeout: .now() + 10.0) == .success
    }

    func testDisposingAfterThousandsOfFailuresKeepsTheStackFlat() {
        let attempts = Atomic(value: 0)
        let reached = DispatchSemaphore(value: 0)
        let reachedOnce = Atomic(value: false)
        let signal = retryingOnError(flakySignal(failing: Int.max, attempts: attempts), retryDelay: { _, failures in
            if failures >= 3000, !reachedOnce.swap(true) {
                reached.signal()
            }
            return 0.0
        })
        let disposable = signal.start()
        XCTAssertEqual(reached.wait(timeout: .now() + 30.0), .success)

        XCTAssertTrue(onDispatchSizedStack {
            disposable.dispose()
        })

        // At most one wait that was already firing starts an attempt after the dispose.
        let afterDispose = attempts.with { $0 }
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertLessThanOrEqual(attempts.with { $0 }, afterDispose + 1)
    }

    func testCompletionAfterThousandsOfFailuresReachesTheSubscriber() {
        self.completesAfterThousandsOfFailures(endsOn: nil)
    }

    /// An attempt that ends on another thread can start the next wait, and that wait the next attempt, before its own
    /// start has returned; the retries go on.
    func testCompletionAfterThousandsOfFailuresOnAnotherQueueReachesTheSubscriber() {
        self.completesAfterThousandsOfFailures(endsOn: Queue(name: "RetryingOnErrorTests"))
    }

    private func completesAfterThousandsOfFailures(endsOn: Queue?) {
        let attempts = Atomic(value: 0)
        let completed = expectation(description: "completed")
        let disposable = retryingOnError(flakySignal(failing: 3000, attempts: attempts, endsOn: endsOn), retryDelay: { _, _ in
            return 0.0
        }).start(completed: {
            completed.fulfill()
        })
        wait(for: [completed], timeout: 30.0)
        XCTAssertEqual(attempts.with { $0 }, 3001)

        XCTAssertTrue(onDispatchSizedStack {
            disposable.dispose()
        })
    }

    func testFailuresCountInARowAndANilDelayPassesTheErrorOn() {
        let attempts = Atomic(value: 0)
        let seen = Atomic<[Int]>(value: [])
        let failed = expectation(description: "failed")
        let _ = retryingOnError(flakySignal(failing: Int.max, attempts: attempts), retryDelay: { error, failures in
            let _ = seen.modify { $0 + [failures] }
            XCTAssertEqual(error, failures)
            return failures < 3 ? 0.0 : nil
        }).start(error: { error in
            XCTAssertEqual(error, 3)
            failed.fulfill()
        })
        wait(for: [failed], timeout: 10.0)
        XCTAssertEqual(seen.with { $0 }, [1, 2, 3])
        XCTAssertEqual(attempts.with { $0 }, 3)
    }
}
