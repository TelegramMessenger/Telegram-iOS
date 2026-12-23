import Foundation
import SwiftSignalKit

/// Every value of `early` until `published` gives its first, then only `published`'s values; completes when `published`
/// completes. The two may emit on any queues. The app's launch uses it to let the wakeup manager keep the primary
/// account's connection from its hand-off to the chat list (`launchPrimaryAccountContext`), before every account is
/// published (`activeAccountContexts`). Values are delivered under a recursive lock, so an early value is never delivered
/// after a published one, and a subscriber that makes either emit again on its own thread does not deadlock.
public func earlyValuesUntilPublished<T>(early: Signal<T, NoError>, published: Signal<T, NoError>) -> Signal<T, NoError> {
    return Signal { subscriber in
        let lock = NSRecursiveLock()
        var didPublish = false
        let disposables = DisposableSet()
        // No early value counts once one is published: the early source is no longer listened to.
        let earlyDisposable = MetaDisposable()
        disposables.add(earlyDisposable)
        disposables.add(published.start(next: { value in
            lock.lock()
            didPublish = true
            subscriber.putNext(value)
            lock.unlock()
            earlyDisposable.dispose()
        }, completed: {
            subscriber.putCompletion()
        }))
        lock.lock()
        let published = didPublish
        lock.unlock()
        if !published {
            earlyDisposable.set(early.start(next: { value in
                lock.lock()
                if !didPublish {
                    subscriber.putNext(value)
                }
                lock.unlock()
            }))
        }
        return disposables
    }
}
