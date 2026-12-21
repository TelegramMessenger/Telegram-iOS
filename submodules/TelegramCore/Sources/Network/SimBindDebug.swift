#if DEBUG
import Foundation
import SwiftSignalKit
import SimBindRules

/// Who confirms the SIM in a simulated freeze (Debug Settings ▸ "Simulated SIM Role"): the simulated state takes
/// `bound` and `primary` from it, so every text of the frozen screen can be seen without a server.
public enum SimBindDebugRole: String, CaseIterable {
    /// This device is the account's main device: `bound`, `primary`.
    case thisDevice
    /// Another device is: `bound`, not `primary`.
    case anotherDevice
    /// The account has no main device yet: neither.
    case noMainDevice
}

/// SIM binding (India), simulated (Debug Settings ▸ "Simulate SIM Freeze"). While on, the network gate answers every
/// call a frozen session refuses as the server would, `401 SIM_BIND_REQUIRED`, without sending it (so the gate turns
/// held), `SimBindStateContext` reads every state as `restricted`, and `TelegramEngine.AccountData.simBindState()`
/// reports a restricted state (`simBindDebugOverlay`), never saved. Turning it off probes at once while the gate is held
/// (`SimBindStateContext`), and the server's real state releases the hold. Both settings are kept across launches, so a
/// launch under the simulation starts frozen; the frozen screen has a button that turns it off (DEBUG builds).
public enum SimBindDebug {
    private static let simulatesFreezeKey = "SimBindDebug.simulatesFreeze"
    private static let simulatedRoleKey = "SimBindDebug.simulatedRole"
    private static let uiOverrideKey = "SimBindDebug.uiOverride"
    private static let simulatedPromptKey = "SimBindDebug.simulatedPrompt"
    private static let simulatesLimitedKey = "SimBindDebug.simulatesLimited"
    private static let diagnosticsOverrideKey = "SimBindDebug.diagnosticsOverride"

    private static let currentDiagnosticsOverride = Atomic<Bool>(value: UserDefaults.standard.bool(forKey: SimBindDebug.diagnosticsOverrideKey))
    private static let diagnosticsOverridePromise = ValuePromise<Bool>(SimBindDebug.currentDiagnosticsOverride.with { $0 }, ignoreRepeated: true)

    private static let currentLimited = Atomic<Bool>(value: UserDefaults.standard.bool(forKey: SimBindDebug.simulatesLimitedKey))
    private static let limitedPromise = ValuePromise<Bool>(SimBindDebug.currentLimited.with { $0 }, ignoreRepeated: true)

    private static let currentUIOverride = Atomic<SimBindDebugUI?>(value: UserDefaults.standard.string(forKey: SimBindDebug.uiOverrideKey).flatMap(SimBindDebugUI.init(rawValue:)))
    private static let uiOverridePromise = ValuePromise<SimBindDebugUI?>(SimBindDebug.currentUIOverride.with { $0 }, ignoreRepeated: true)

    private static let currentPrompt = Atomic<SimBindPromptKind?>(value: UserDefaults.standard.string(forKey: SimBindDebug.simulatedPromptKey).flatMap(SimBindPromptKind.init(rawValue:)))
    private static let promptPromise = ValuePromise<SimBindPromptKind?>(SimBindDebug.currentPrompt.with { $0 }, ignoreRepeated: true)

    private static let current = Atomic<Bool>(value: UserDefaults.standard.bool(forKey: SimBindDebug.simulatesFreezeKey))
    private static let promise = ValuePromise<Bool>(SimBindDebug.current.with { $0 }, ignoreRepeated: true)

    private static let currentRole = Atomic<SimBindDebugRole?>(value: UserDefaults.standard.string(forKey: SimBindDebug.simulatedRoleKey).flatMap(SimBindDebugRole.init(rawValue:)))
    private static let rolePromise = ValuePromise<SimBindDebugRole?>(SimBindDebug.currentRole.with { $0 }, ignoreRepeated: true)

    public static var simulatesFreeze: Bool {
        get {
            return SimBindDebug.current.with { $0 }
        }
        set {
            let _ = SimBindDebug.current.swap(newValue)
            UserDefaults.standard.set(newValue, forKey: SimBindDebug.simulatesFreezeKey)
            SimBindDebug.promise.set(newValue)
        }
    }

    /// `simulatesFreeze` as it changes, for the switch.
    public static var simulatesFreezeSignal: Signal<Bool, NoError> {
        return SimBindDebug.promise.get()
    }

    /// The simulated freeze's role; nil keeps the server's `bound` and `primary`.
    public static var simulatedRole: SimBindDebugRole? {
        get {
            return SimBindDebug.currentRole.with { $0 }
        }
        set {
            let _ = SimBindDebug.currentRole.swap(newValue)
            UserDefaults.standard.set(newValue?.rawValue, forKey: SimBindDebug.simulatedRoleKey)
            SimBindDebug.rolePromise.set(newValue)
        }
    }

    /// `simulatedRole` as it changes.
    public static var simulatedRoleSignal: Signal<SimBindDebugRole?, NoError> {
        return SimBindDebug.rolePromise.get()
    }

    /// Debug Settings ▸ "SIM Binding UI": nil follows the server's `sim_bind_enabled` and `sim_bind_native`.
    public static var uiOverride: SimBindDebugUI? {
        get {
            return SimBindDebug.currentUIOverride.with { $0 }
        }
        set {
            let _ = SimBindDebug.currentUIOverride.swap(newValue)
            UserDefaults.standard.set(newValue?.rawValue, forKey: SimBindDebug.uiOverrideKey)
            SimBindDebug.uiOverridePromise.set(newValue)
        }
    }

    /// `uiOverride` as it changes.
    public static var uiOverrideSignal: Signal<SimBindDebugUI?, NoError> {
        return SimBindDebug.uiOverridePromise.get()
    }

    /// Debug Settings ▸ "Simulated SIM Prompt": replaces the state's `prompt` on reading, never saved; nil keeps the
    /// server's.
    public static var simulatedPrompt: SimBindPromptKind? {
        get {
            return SimBindDebug.currentPrompt.with { $0 }
        }
        set {
            let _ = SimBindDebug.currentPrompt.swap(newValue)
            UserDefaults.standard.set(newValue?.rawValue, forKey: SimBindDebug.simulatedPromptKey)
            SimBindDebug.promptPromise.set(newValue)
        }
    }

    /// `simulatedPrompt` as it changes.
    public static var simulatedPromptSignal: Signal<SimBindPromptKind?, NoError> {
        return SimBindDebug.promptPromise.get()
    }

    /// Debug Settings ▸ "Simulate Limited": the gate answers `messages.sendMessage`, `sendMedia`, `sendMultiMedia` and
    /// `forwardMessages` `403 SIM_BIND_LIMITED` without sending them (they wait as limited), and every state reads as
    /// `limited`, never saved.
    public static var simulatesLimited: Bool {
        get {
            return SimBindDebug.currentLimited.with { $0 }
        }
        set {
            let _ = SimBindDebug.currentLimited.swap(newValue)
            UserDefaults.standard.set(newValue, forKey: SimBindDebug.simulatesLimitedKey)
            SimBindDebug.limitedPromise.set(newValue)
        }
    }

    /// `simulatesLimited` as it changes.
    public static var simulatesLimitedSignal: Signal<Bool, NoError> {
        return SimBindDebug.limitedPromise.get()
    }

    /// Debug Settings ▸ "SIM Diagnostics": `On` records and sends SIM binding's diagnostics whatever the server's
    /// `sim_bind_diagnostics` says (`simBindDiagnosticsSwitch`); off follows the server.
    public static var diagnosticsOverride: Bool {
        get {
            return SimBindDebug.currentDiagnosticsOverride.with { $0 }
        }
        set {
            let _ = SimBindDebug.currentDiagnosticsOverride.swap(newValue)
            UserDefaults.standard.set(newValue, forKey: SimBindDebug.diagnosticsOverrideKey)
            SimBindDebug.diagnosticsOverridePromise.set(newValue)
        }
    }

    /// `diagnosticsOverride` as it changes.
    public static var diagnosticsOverrideSignal: Signal<Bool, NoError> {
        return SimBindDebug.diagnosticsOverridePromise.get()
    }
}

/// Debug Settings ▸ "SIM Binding UI": Part 3's UI on whatever the server's switches say.
public enum SimBindDebugUI: String, CaseIterable {
    /// `sim_bind_enabled` on, `sim_bind_native` off.
    case on
    /// Both on.
    case onNative
}

/// The state the app sees under the simulations: `state` itself while none is on. A simulated freeze makes `state` (or,
/// never heard, an empty one) `restricted` and `required`; a simulated role sets `bound` and `primary` (with or without
/// the freeze, so that SIM Verification's variants show too); a simulated prompt replaces `prompt`; `limited` makes it
/// `limited`.
func simBindDebugOverlay(_ state: SimBindState?, simulatesFreeze: Bool, role: SimBindDebugRole?, prompt: SimBindPromptKind?, limited: Bool) -> SimBindState? {
    guard simulatesFreeze || role != nil || prompt != nil || limited else {
        return state
    }
    var result = state ?? SimBindState(bound: false, primary: false, weak: false, untilDate: nil, required: false, restricted: false)
    if simulatesFreeze {
        result.required = true
        result.restricted = true
        result.limited = false
    }
    if let prompt {
        result.prompt = prompt
    }
    if limited && !simulatesFreeze {
        result.required = true
        result.limited = true
    }
    switch role {
    case .thisDevice:
        result.bound = true
        result.primary = true
    case .anotherDevice:
        result.bound = true
        result.primary = false
    case .noMainDevice:
        result.bound = false
        result.primary = false
    case nil:
        break
    }
    return result
}
#endif
