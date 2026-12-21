import Foundation
import SwiftSignalKit

/// Whether the app is in the foreground, for one account, as the app sets it (`SharedWakeupManager`). `get()` reads
/// false until the app first sets it, as the `Promise<Bool>(false)` this replaced did; `reported` is nil until then, so
/// that SIM binding's diagnostics never take that placeholder for the app's state (a cold launch in the foreground read
/// as a background one).
public final class AccountApplicationInForeground {
    private let value = Promise<Bool>(false)
    private let reportedValue = ValuePromise<Bool?>(nil, ignoreRepeated: true)

    public init() {
    }

    public func set(_ signal: Signal<Bool, NoError>) {
        let reportedValue = self.reportedValue
        self.value.set(signal |> beforeNext { next in
            reportedValue.set(next)
        })
    }

    public func get() -> Signal<Bool, NoError> {
        return self.value.get()
    }

    /// What the app last said; nil before it first did.
    var reported: Signal<Bool?, NoError> {
        return self.reportedValue.get()
    }
}
