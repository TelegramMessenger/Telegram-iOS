import Foundation
import SwiftSignalKit

// A join's kind lookup (`GroupCallMediaPath.resolvedStreamKind`), which runs before the call exists and so before
// anything is on screen. A slow answer shows progress after `progressDelay` (a quick one shows nothing), which the user
// can cancel; `cancel()`, called when another call starts meanwhile, ends it too, so a late answer never starts a
// second call. The progress is taken down on every end, before `completion` runs. Main queue.
final class GroupCallKindLookup {
    private let disposable = MetaDisposable()

    deinit {
        self.disposable.dispose()
    }

    func start(_ kind: Signal<Bool, NoError>, progressDelay: Double, showProgress: @escaping (_ cancel: @escaping () -> Void) -> Disposable, completion: @escaping (Bool) -> Void) {
        let progressDisposable = MetaDisposable()
        let progress = Signal<Never, NoError> { [weak self] _ in
            return showProgress({
                self?.cancel()
            })
        }
        |> runOn(Queue.mainQueue())
        |> delay(progressDelay, queue: Queue.mainQueue())

        var isDone = false
        self.disposable.set((kind
        |> take(1)
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        |> deliverOnMainQueue).startStrict(next: { isStream in
            isDone = true
            progressDisposable.dispose()
            completion(isStream)
        }, completed: {
            isDone = true
            progressDisposable.dispose()
        }))
        // A known kind has answered synchronously by now: no progress for it.
        if !isDone {
            progressDisposable.set(progress.startStrict())
        }
    }

    func cancel() {
        self.disposable.set(nil)
    }
}
