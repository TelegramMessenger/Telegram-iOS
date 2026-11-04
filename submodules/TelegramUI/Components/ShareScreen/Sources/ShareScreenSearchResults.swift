import Foundation
import SwiftSignalKit

// A search emits `(results, isComplete)`: the local results first, then the final ones once the
// remote search is done too. Showing the first as they arrive made the list jump between the two
// (and flash "no results" while only the remote part could find anything), so a page keeps its
// previous results until the complete ones arrive. Partial results get through only when the
// remote part takes longer than `partialResultsDelay` (offline, a slow network): a later emission
// replaces a delayed one before it is delivered.
func shareScreenSearchResults<T>(_ signal: Signal<(T, Bool), NoError>, partialResultsDelay: Double = 1.0, queue: Queue = .mainQueue()) -> Signal<(T, Bool), NoError> {
    return signal
    |> mapToSignal { value -> Signal<(T, Bool), NoError> in
        if value.1 {
            return .single(value)
        } else {
            return .single(value) |> delay(partialResultsDelay, queue: queue)
        }
    }
}
