import Foundation

/// What the server's `next_check` asks for (spec B.3).
public enum SimRoutineDue: Equatable {
    case none
    /// A future time: a routine check then.
    case at(Int32)
    /// A time at or before now that was not handled yet: one check, then it is handled.
    case now(token: Int32)
}

public func simRoutineDue(nextCheck: Int32?, now: Int32, handledToken: Int32?) -> SimRoutineDue {
    guard let nextCheck else {
        return .none
    }
    if nextCheck > now {
        return .at(nextCheck)
    }
    if nextCheck == handledToken {
        return .none
    }
    return .now(token: nextCheck)
}

/// `InputSimStatus.trigger`.
public enum SimReportTrigger: String, Equatable {
    case daily
    case launch
    case resume
    case push
    case bind
    case recovery
    case permissionResult = "permission_result"
}

public enum SimDeviceRole: Equatable {
    /// `bound && primary`.
    case mainDevice
    /// `bound`, not `primary`.
    case anotherDevice
    /// Not `bound`.
    case none
}

public func simDeviceRole(bound: Bool, primary: Bool) -> SimDeviceRole {
    if !bound {
        return .none
    }
    return primary ? .mainDevice : .anotherDevice
}

/// Everything that decides whether a routine report goes (spec D). The server's binding UI switch (`sim_bind_enabled`)
/// is not one of them: a main device reports whatever it says (the server's note of 2026-12-20).
public struct SimRoutineInput: Equatable {
    /// `.launch`, `.resume`, `.daily` or `.push`.
    public var trigger: SimReportTrigger
    public var role: SimDeviceRole
    public var checkerAvailable: Bool
    public var hasPhoneNumber: Bool
    public var restricted: Bool
    public var limited: Bool
    public var flowRunning: Bool
    public var reportInFlight: Bool
    /// `NOT_IN_SCOPE` or `MOBILE_REQUIRED` seen in this process.
    public var stopped: Bool
    public var floodWaitUntil: Int32?
    public var lastRoutineReportAt: Int32?
    public var lastAnswerAt: Int32?
    public var now: Int32

    public init(trigger: SimReportTrigger, role: SimDeviceRole, checkerAvailable: Bool, hasPhoneNumber: Bool, restricted: Bool, limited: Bool, flowRunning: Bool, reportInFlight: Bool, stopped: Bool, floodWaitUntil: Int32?, lastRoutineReportAt: Int32?, lastAnswerAt: Int32?, now: Int32) {
        self.trigger = trigger
        self.role = role
        self.checkerAvailable = checkerAvailable
        self.hasPhoneNumber = hasPhoneNumber
        self.restricted = restricted
        self.limited = limited
        self.flowRunning = flowRunning
        self.reportInFlight = reportInFlight
        self.stopped = stopped
        self.floodWaitUntil = floodWaitUntil
        self.lastRoutineReportAt = lastRoutineReportAt
        self.lastAnswerAt = lastAnswerAt
        self.now = now
    }
}

/// Launch and return to the app share this floor, which also bounds them to 24 a day.
public let simRoutineReportFloor: Int32 = 3600
/// A push is skipped when a report was answered this recently.
public let simPushReportFloor: Int32 = 60

public func simRoutineReportAllowed(_ input: SimRoutineInput) -> Bool {
    guard input.role == .mainDevice, input.checkerAvailable, input.hasPhoneNumber else {
        return false
    }
    guard !input.flowRunning, !input.reportInFlight, !input.stopped else {
        return false
    }
    if let floodWaitUntil = input.floodWaitUntil, floodWaitUntil > input.now {
        return false
    }
    switch input.trigger {
    case .push:
        if let lastAnswerAt = input.lastAnswerAt, lastAnswerAt <= input.now, input.now - lastAnswerAt < simPushReportFloor {
            return false
        }
        return true
    case .daily:
        return !input.restricted && !input.limited
    case .launch, .resume:
        if input.restricted || input.limited {
            return false
        }
        if let last = input.lastRoutineReportAt, last <= input.now, input.now - last < simRoutineReportFloor {
            return false
        }
        return true
    case .bind, .recovery, .permissionResult:
        return false
    }
}
