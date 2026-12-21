import Foundation
import NetworkPrimitives
import SwiftSignalKit

/// One refresh of a pull sync (launch sync time, Part 4): `answered` (stored; `nextMillis` is the wait until the next
/// refresh when the sync keeps a schedule of its own), `refused` (a definite error: nothing stored, the sync's period
/// runs on), `failed` (a transient error: the refresh machine retries it after its backoff). The old path's loops are
/// built from the same one-shot functions and ignore it.
enum RefreshOutcome: Equatable {
    case answered(nextMillis: Int?)
    case refused
    case failed
}

/// A request's error as a refresh's outcome: definite (`historyFillRequestErrorIsDefinite`: a 4xx, a TL error) or
/// transient (a flood wait, a server error, the network).
func refreshOutcome(failure error: MTRpcError) -> RefreshOutcome {
    return historyFillRequestErrorIsDefinite(error) ? .refused : .failed
}

/// A request's answer or its error, through a signal that cannot fail (`MTRpcError` is not an `Error`, so no `Result`).
enum RefreshAnswer<T> {
    case value(T)
    case error(MTRpcError)
}

func refreshAnswer<T>(_ request: Signal<T, MTRpcError>) -> Signal<RefreshAnswer<T>, NoError> {
    return request
    |> map { RefreshAnswer<T>.value($0) }
    |> `catch` { error -> Signal<RefreshAnswer<T>, NoError> in
        return .single(.error(error))
    }
}

/// `work` run for its effects: a signal of `T` that sends nothing and completes when `work` does.
func refreshQuiet<T>(_ work: Signal<Never, NoError>) -> Signal<T, NoError> {
    return Signal { subscriber in
        return work.start(completed: {
            subscriber.putCompletion()
        })
    }
}
