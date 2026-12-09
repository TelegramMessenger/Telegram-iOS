import Foundation
import SwiftSignalKit

/// Subscribe before the initial emission so a toggle cannot be lost at startup.
public func ayuGramSettingsChanges() -> Signal<Void, NoError> {
    return Signal { subscriber in
        let observer = NotificationCenter.default.addObserver(forName: AyuGramFeatures.settingsChanged, object: nil, queue: nil) { _ in
            subscriber.putNext(Void())
        }
        subscriber.putNext(Void())
        return ActionDisposable {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

/// Pauses a cold request without acknowledging or deleting its queued operation.
/// Unlike mapToSignal over an infinite settings stream, this forwards the source's
/// completion so finite sync operations can settle normally.
func ayuGramPrivacyGated<T, E>(_ source: Signal<T, E>, feature: AyuGramFeature, allowWhileEnabled: @escaping () -> Bool = { false }) -> Signal<T, E> {
    return Signal { subscriber in
        let active = MetaDisposable()
        let lock = NSRecursiveLock()
        let settings = (ayuGramSettingsChanges()
        |> map { (AyuGramFeatures.isEffective(feature) && !allowWhileEnabled()) }
        |> distinctUntilChanged).start(next: { _ in
            lock.lock()
            defer { lock.unlock() }
            if (AyuGramFeatures.isEffective(feature) && !allowWhileEnabled()) {
                active.set(nil)
            } else {
                // Install a disposable slot before starting: a synchronous next
                // callback may enable privacy and dispose this slot reentrantly.
                let request = MetaDisposable()
                active.set(request)
                request.set(source.start(next: { subscriber.putNext($0) }, error: { subscriber.putError($0) }, completed: { subscriber.putCompletion() }))
            }
        })
        return ActionDisposable {
            settings.dispose()
            active.dispose()
        }
    }
}
