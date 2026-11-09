import Foundation
import SwiftSignalKit
import MtProtoKit

/// The wait before a read-state request that failed is asked again, after its `failures`-th failure in a row: 200 ms per
/// failure, at most 5 s (the account machine's `retryDelay`, as `forumTopicListRetryDelay`).
func readStateRetryDelay(failures: Int) -> Double {
    return min(5.0, 0.2 * Double(failures))
}

/// A request that keeps failing with transient errors is logged on its first failure and every this many after, so one
/// that never succeeds can be told from a slow one. It is still asked again.
private let readStateRequestFailureLogInterval = 10

/// `request`, a read-state request (M6's decision 0, R-1): a transient error is asked again after `readStateRetryDelay`,
/// for as long as it lasts; a definite answer (`historyFillRequestErrorIsDefinite`: any 4xx but a flood wait, a `TL_`
/// text, CHANNEL_PRIVATE) is logged with its reason and becomes nil, which ends it. `describe` names the request in the
/// log and runs only when a line is logged.
func readStateRequestRetryingTransientErrors<T>(_ request: Signal<T, MTRpcError>, describe: @escaping () -> String) -> Signal<T?, NoError> {
    return requestRetryingTransientErrorsEndingOnDefiniteAnswer(request, logTag: "SynchronizePeerReadStates", describe: describe)
}

/// `request` with the read-state retry (`readStateRequestRetryingTransientErrors`), logged under `logTag`: a transient
/// error is asked again with the backoff, a definite answer is logged and becomes nil. The operation-log loops use it
/// for the requests whose answer they need (M6's O-2, O-6).
func requestRetryingTransientErrorsEndingOnDefiniteAnswer<T>(_ request: Signal<T, MTRpcError>, logTag: String, describe: @escaping () -> String) -> Signal<T?, NoError> {
    return requestRetryingTransientErrors(request, logTag: logTag, describe: describe)
    |> map { value -> T? in
        return value
    }
    |> `catch` { _ -> Signal<T?, NoError> in
        return .single(nil)
    }
}

/// `request` with the read-state retry, logged under `logTag`: a transient error is asked again after
/// `readStateRetryDelay`, for as long as it lasts; a definite answer (`historyFillRequestErrorIsDefinite`) is logged with
/// its reason and is the signal's error, so a caller's own handling of an error now sees only definite answers (M6's
/// O-6: the operation-log loops dropped their entry on any error).
func requestRetryingTransientErrors<T>(_ request: Signal<T, MTRpcError>, logTag: String, describe: @escaping () -> String) -> Signal<T, MTRpcError> {
    return requestRetryingTransientErrors(request, logTag: logTag, describe: describe, failures: 0)
}

private func requestRetryingTransientErrors<T>(_ request: Signal<T, MTRpcError>, logTag: String, describe: @escaping () -> String, failures: Int) -> Signal<T, MTRpcError> {
    return request
    |> `catch` { error -> Signal<T, MTRpcError> in
        if historyFillRequestErrorIsDefinite(error) {
            Logger.shared.log(logTag, "\(describe()): \(error.errorCode) \(error.errorDescription ?? ""), a definite answer; not asked again")
            return .fail(error)
        }
        let failures = failures + 1
        let wait = readStateRetryDelay(failures: failures)
        if failures == 1 || failures % readStateRequestFailureLogInterval == 0 {
            Logger.shared.log(logTag, "\(describe()): \(error.errorCode) \(error.errorDescription ?? ""), failure \(failures); asked again in \(wait) s")
        }
        return Signal<Void, MTRpcError>.single(Void())
        |> delay(wait, queue: Queue.concurrentDefaultQueue())
        |> mapToSignal { _ -> Signal<T, MTRpcError> in
            return requestRetryingTransientErrors(request, logTag: logTag, describe: describe, failures: failures)
        }
    }
}
