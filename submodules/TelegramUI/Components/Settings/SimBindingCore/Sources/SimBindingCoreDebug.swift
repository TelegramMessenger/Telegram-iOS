#if DEBUG
import Foundation
import SwiftSignalKit
import SimBindRules

/// Debug Settings ▸ SIM BINDING ▸ "Simulated SIM Check": an answer of iOS's check, instead of CoreTelephony.
public enum SimBindDebugCheck: String, CaseIterable {
    case notAuthorized
    case availableHigh
    case availableLow
    case unavailable
    case restricted
    case notSupported

    /// iOS's answer (spec O): the authorization, and the hint once authorized.
    var answer: (authorization: SimAuthorization, hint: SimHint?) {
        switch self {
        case .notAuthorized:
            return (.notAuthorized, nil)
        case .availableHigh:
            return (.authorized, .availableHigh)
        case .availableLow:
            return (.authorized, .availableLow)
        case .unavailable:
            return (.authorized, .unavailableHigh)
        case .restricted:
            return (.restricted, nil)
        case .notSupported:
            return (.notSupported, nil)
        }
    }
}

/// The app core's debug simulations (DEBUG builds, kept across launches): the iOS check and the SMS capability.
public enum SimBindingCoreDebug {
    private static let simulatedCheckKey = "SimBindDebug.simulatedCheck"
    private static let simulatesSmsCapabilityKey = "SimBindDebug.simulatesSmsCapability"

    private static let currentCheck = Atomic<SimBindDebugCheck?>(value: UserDefaults.standard.string(forKey: SimBindingCoreDebug.simulatedCheckKey).flatMap(SimBindDebugCheck.init(rawValue:)))
    private static let checkPromise = ValuePromise<SimBindDebugCheck?>(SimBindingCoreDebug.currentCheck.with { $0 }, ignoreRepeated: true)
    private static let currentSmsCapability = Atomic<Bool>(value: UserDefaults.standard.bool(forKey: SimBindingCoreDebug.simulatesSmsCapabilityKey))
    private static let smsCapabilityPromise = ValuePromise<Bool>(SimBindingCoreDebug.currentSmsCapability.with { $0 }, ignoreRepeated: true)

    /// Replaces CoreTelephony's check; nil is the real one. An interactive check from `notAuthorized` asks a stand-in
    /// alert, whose Allow turns it into `availableHigh` (kept, as iOS keeps an authorization).
    public static var simulatedCheck: SimBindDebugCheck? {
        get {
            return SimBindingCoreDebug.currentCheck.with { $0 }
        }
        set {
            let _ = SimBindingCoreDebug.currentCheck.swap(newValue)
            if let newValue {
                UserDefaults.standard.set(newValue.rawValue, forKey: SimBindingCoreDebug.simulatedCheckKey)
            } else {
                UserDefaults.standard.removeObject(forKey: SimBindingCoreDebug.simulatedCheckKey)
            }
            SimBindingCoreDebug.checkPromise.set(newValue)
        }
    }

    public static var simulatedCheckSignal: Signal<SimBindDebugCheck?, NoError> {
        return SimBindingCoreDebug.checkPromise.get()
    }

    /// Treats this device as able to send SMS (the simulator): the composer is an alert with the number and the token.
    public static var simulatesSmsCapability: Bool {
        get {
            return SimBindingCoreDebug.currentSmsCapability.with { $0 }
        }
        set {
            let _ = SimBindingCoreDebug.currentSmsCapability.swap(newValue)
            UserDefaults.standard.set(newValue, forKey: SimBindingCoreDebug.simulatesSmsCapabilityKey)
            SimBindingCoreDebug.smsCapabilityPromise.set(newValue)
        }
    }

    public static var simulatesSmsCapabilitySignal: Signal<Bool, NoError> {
        return SimBindingCoreDebug.smsCapabilityPromise.get()
    }
}
#endif
