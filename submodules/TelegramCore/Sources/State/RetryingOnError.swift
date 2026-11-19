import Foundation
import SwiftSignalKit

/// `signal`, started again after each failure that `retryDelay` gives a wait for: `retryDelay(error, failures)` sees
/// the error and this subscription's failures in a row so far (1 on the first), and nil passes the error on. Disposing
/// it ends the retries, the wait included.
///
/// One attempt is subscribed at a time, and the next starts from `queue` once the wait is over, so a signal that fails
/// for an hour holds one subscription and the stack stays flat. A retry written as a `catch` whose handler starts the
/// next attempt nests every attempt inside the one before it: disposing one 422 attempts deep (a topic-list page that
/// failed every 5 s for 35 minutes) overflowed the Postbox queue's stack.
func retryingOnError<T, E>(_ signal: Signal<T, E>, queue: Queue = Queue.concurrentDefaultQueue(), retryDelay: @escaping (_ error: E, _ failures: Int) -> Double?) -> Signal<T, E> {
    return Signal { subscriber in
        let failures = Atomic(value: 0)
        let isDisposed = Atomic(value: false)
        // Each attempt and each wait goes into a disposable of its own, set here before it starts: one that ends on
        // another thread can start the next step before its own start returns, and setting it here only afterwards
        // would dispose that next step and end the retries.
        let currentAttempt = MetaDisposable()
        let currentWait = MetaDisposable()

        func startAttempt() {
            if isDisposed.with({ $0 }) {
                return
            }
            let attempt = MetaDisposable()
            currentAttempt.set(attempt)
            attempt.set(signal.start(next: { value in
                subscriber.putNext(value)
            }, error: { error in
                let count = failures.modify { $0 + 1 }
                guard let seconds = retryDelay(error, count) else {
                    subscriber.putError(error)
                    return
                }
                let wait = MetaDisposable()
                currentWait.set(wait)
                wait.set((Signal<Never, NoError>.complete()
                |> delay(seconds, queue: queue)).start(completed: {
                    startAttempt()
                }))
            }, completed: {
                subscriber.putCompletion()
            }))
        }

        startAttempt()

        return ActionDisposable {
            let _ = isDisposed.swap(true)
            currentAttempt.dispose()
            currentWait.dispose()
        }
    }
}
