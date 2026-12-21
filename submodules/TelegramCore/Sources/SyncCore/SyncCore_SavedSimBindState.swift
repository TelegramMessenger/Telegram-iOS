import Foundation
import Postbox
import SwiftSignalKit
import SimBindRules

/// SIM binding (India): the account's last `account.simBindState` from the server, as `SimBindStateContext` saved it
/// (`PreferencesKeys.simBindState`), with the Unix time it was received. A cache: it shows the frozen screen from the
/// first frame at launch and makes the context ask the server; it never starts, keeps or lifts the network gate's hold.
struct SavedSimBindState: Codable, Equatable {
    var bound: Bool
    var primary: Bool
    var weak: Bool
    var untilDate: Int32?
    var required: Bool
    var restricted: Bool
    // The revision of 2026-12-19: optional, so that a state saved before it still reads.
    var limited: Bool?
    /// `SimBindPromptKind`'s raw value (the bytes Part 2 saved); one this build does not know reads as none.
    var prompt: String?
    var nextCheck: Int32?
    var lastSeq: Int64?
    var receivedAt: Int32

    init(state: SimBindState, receivedAt: Int32) {
        self.bound = state.bound
        self.primary = state.primary
        self.weak = state.weak
        self.untilDate = state.untilDate
        self.required = state.required
        self.restricted = state.restricted
        self.limited = state.limited
        self.prompt = state.prompt?.rawValue
        self.nextCheck = state.nextCheck
        self.lastSeq = state.lastSeq
        self.receivedAt = receivedAt
    }

    var state: SimBindState {
        return SimBindState(
            bound: self.bound,
            primary: self.primary,
            weak: self.weak,
            untilDate: self.untilDate,
            required: self.required,
            restricted: self.restricted,
            limited: self.limited ?? false,
            prompt: self.prompt.flatMap(SimBindPromptKind.init(rawValue:)),
            nextCheck: self.nextCheck,
            lastSeq: self.lastSeq
        )
    }
}

/// The account's saved SIM-binding state, nil when the server has never reported one; updated as each fresh one is
/// saved.
func savedSimBindState(postbox: Postbox) -> Signal<SimBindState?, NoError> {
    return postbox.preferencesView(keys: [PreferencesKeys.simBindState])
    |> map { view -> SimBindState? in
        return view.values[PreferencesKeys.simBindState]?.get(SavedSimBindState.self)?.state
    }
    |> distinctUntilChanged
}

func saveSimBindState(postbox: Postbox, state: SimBindState, receivedAt: Int32) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> Void in
        transaction.setPreferencesEntry(key: PreferencesKeys.simBindState, value: PreferencesEntry(SavedSimBindState(state: state, receivedAt: receivedAt)))
    }
    |> ignoreValues
}
