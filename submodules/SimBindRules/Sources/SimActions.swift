import Foundation

/// What this device can do for SIM binding (spec A).
public struct SimDeviceCapability: Equatable {
    /// An iPhone, not iOS-on-Mac, that can send SMS (Part 2's rule).
    public var canConfirm: Bool
    /// Can confirm, and iOS has the SIM check (iOS 27).
    public var canCheck: Bool
    /// Can check, the server allows native binding, and it did not answer `SIM_BIND_UNAVAILABLE` in this process.
    public var canBindNatively: Bool

    public init(canConfirm: Bool, checkerAvailable: Bool, nativeEnabled: Bool, nativeUnavailable: Bool) {
        self.canConfirm = canConfirm
        self.canCheck = canConfirm && checkerAvailable
        self.canBindNatively = self.canCheck && nativeEnabled && !nativeUnavailable
    }
}

/// A way to bind: Flow C, Flow B, Flow A.
public enum SimBindWay: Hashable {
    case native
    case sms
    case code
}

/// The server's `prompt` (§5). The raw values are what Part 2 saves.
public enum SimBindPromptKind: String, Equatable {
    case permission
    case warning
    case bind
}

/// The SIM Verification screen's main button (spec B.5).
public enum SimVerificationMainAction: Equatable {
    /// Passive: this device has nothing to do.
    case none
    /// `SIM_BIND_NOT_IN_SCOPE`: not needed for this account.
    case notNeeded
    /// A fresh interactive report, trigger `recovery`.
    case verifyNow
    /// A fresh interactive report, trigger `permission_result`.
    case allowSimCheck
    /// Bind this device (no main device yet, or a main device that cannot check).
    case confirmSimCard(SimBindWay)
    /// Move the main device here (another device is the main one).
    case makeMainDevice(SimBindWay)
    /// The main device's rebind after the server did not take a matched report (spec B, escalation): by SMS or code,
    /// never natively.
    case confirmAgain(SimBindWay)
}

public struct SimVerificationActions: Equatable {
    public var main: SimVerificationMainAction
    /// The other ways, in order, for the screen's OTHER WAYS list.
    public var otherWays: [SimBindWay]

    public init(main: SimVerificationMainAction, otherWays: [SimBindWay]) {
        self.main = main
        self.otherWays = otherWays
    }
}

public struct SimVerificationInput: Equatable {
    public var capability: SimDeviceCapability
    public var uiEnabled: Bool
    public var role: SimDeviceRole
    public var prompt: SimBindPromptKind?
    public var escalated: Bool
    /// `.sms` and `.code` the server answered `SIM_BIND_UNAVAILABLE` for in this process (native is in `capability`).
    public var unavailableWays: Set<SimBindWay>
    public var notInScope: Bool

    public init(capability: SimDeviceCapability, uiEnabled: Bool, role: SimDeviceRole, prompt: SimBindPromptKind?, escalated: Bool, unavailableWays: Set<SimBindWay>, notInScope: Bool) {
        self.capability = capability
        self.uiEnabled = uiEnabled
        self.role = role
        self.prompt = prompt
        self.escalated = escalated
        self.unavailableWays = unavailableWays
        self.notInScope = notInScope
    }
}

public func simVerificationActions(_ input: SimVerificationInput) -> SimVerificationActions {
    if input.notInScope {
        return SimVerificationActions(main: .notNeeded, otherWays: [])
    }
    guard input.uiEnabled, input.capability.canConfirm else {
        return SimVerificationActions(main: .none, otherWays: [])
    }
    let bindingWays: [SimBindWay] = (input.capability.canBindNatively ? [.native] : []) + [.sms, .code]
    let available: (SimBindWay) -> Bool = { way in
        return !input.unavailableWays.contains(way)
    }

    func binding(_ make: (SimBindWay) -> SimVerificationMainAction, ways: [SimBindWay]) -> SimVerificationActions {
        let ways = ways.filter(available)
        guard let first = ways.first else {
            return SimVerificationActions(main: .none, otherWays: [])
        }
        return SimVerificationActions(main: make(first), otherWays: Array(ways.dropFirst()))
    }

    switch input.role {
    case .mainDevice:
        if input.capability.canCheck {
            if input.escalated {
                // A bound main device renews with reportSimStatus, never another confirmSimBindNative (the server
                // team, 2026-12-20: that is for a first binding or a takeover), so its rebind is the SMS, then the code.
                return binding({ .confirmAgain($0) }, ways: [.sms, .code])
            }
            let otherWays = [SimBindWay.sms, .code].filter(available)
            if input.prompt == .permission {
                return SimVerificationActions(main: .allowSimCheck, otherWays: otherWays)
            }
            return SimVerificationActions(main: .verifyNow, otherWays: otherWays)
        } else {
            return binding({ .confirmSimCard($0) }, ways: [.sms, .code])
        }
    case .none:
        return binding({ .confirmSimCard($0) }, ways: bindingWays)
    case .anotherDevice:
        return binding({ .makeMainDevice($0) }, ways: bindingWays)
    }
}

/// Which flow an answer came from.
public enum SimBindFlowKind: Equatable {
    case report
    case native
    case outbound
    case code
}

/// What a flow's applied state says (spec F: outcomes come from the state, never from the call's success).
public enum SimBindFlowOutcome: Equatable {
    case thisIsMainDevice
    case verified
    case anotherIsMainDevice
    case needsMore
}

public func simBindFlowOutcome(kind: SimBindFlowKind, bound: Bool, primary: Bool, restricted: Bool, limited: Bool, hasPrompt: Bool) -> SimBindFlowOutcome {
    switch kind {
    case .report:
        if !restricted && !limited && !hasPrompt {
            return .verified
        }
        return .needsMore
    case .native, .outbound, .code:
        if bound && primary {
            return .thisIsMainDevice
        }
        if bound {
            return .anotherIsMainDevice
        }
        return .needsMore
    }
}

/// Whether a state read apart from the binding call's own answer (a push or a probe while the SMS is awaited, the probe
/// after `STORE_FAILED` or `TOKEN_INVALID`) proves the binding took: this device is the main one and, when it already
/// was as the flow began (a rebind of a frozen or limited main device), the server asks nothing more of it.
public func simBindStateProvesBinding(wasMainAtStart: Bool, bound: Bool, primary: Bool, restricted: Bool, limited: Bool, hasPrompt: Bool) -> Bool {
    guard bound && primary else {
        return false
    }
    if !wasMainAtStart {
        return true
    }
    return !restricted && !limited && !hasPrompt
}

/// A matched fresh report the server did not take turns the main device's action into a rebind.
public func simEscalates(reportMatched: Bool, outcome: SimBindFlowOutcome) -> Bool {
    return reportMatched && outcome == .needsMore
}

/// Whether `limited`'s toast and notice offer Verify here (else they point to the main device).
public func simLimitedIsActionable(capability: SimDeviceCapability, uiEnabled: Bool, role: SimDeviceRole) -> Bool {
    return capability.canConfirm && uiEnabled && role != .anotherDevice
}
