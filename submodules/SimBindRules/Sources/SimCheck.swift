import Foundation

/// iOS 27's authorization for checking a phone number's SIM (`CTCellularPlanStatus`). iOS has these four; the server's
/// table has a fifth, `not_determined`, which is what `notAuthorized` is reported as (spec B.1).
public enum SimAuthorization: String, CaseIterable, Equatable {
    case notAuthorized
    case authorized
    case restricted
    case notSupported
}

/// iOS's hint whether the number's SIM is in this device, read only once authorized.
public enum SimHint: CaseIterable, Equatable {
    case availableHigh
    case availableLow
    case unavailableHigh
    case unavailableLow
}

/// What one iOS check saw.
public struct SimCheckObservation: Equatable {
    /// Nil when iOS threw: such a check is never reported.
    public var authorization: SimAuthorization?
    /// For an interactive check, the cached authorization read before `requestAuthorization`.
    public var authorizationBefore: SimAuthorization?
    /// Nil when not read (not authorized) or when iOS threw.
    public var hint: SimHint?
    /// Whether `requestAuthorization` ran for this check (only after a tap).
    public var interactive: Bool
    /// The snapshot's time (device clock, seconds).
    public var checkDate: Int32

    public init(authorization: SimAuthorization?, authorizationBefore: SimAuthorization?, hint: SimHint?, interactive: Bool, checkDate: Int32) {
        self.authorization = authorization
        self.authorizationBefore = authorizationBefore
        self.hint = hint
        self.interactive = interactive
        self.checkDate = checkDate
    }
}

/// The statuses iOS ever reports: `numberMismatch` is never sent (spec B.1), and the others are Android's.
public enum SimReportStatus: Equatable {
    case matched
    case noPermission
    case unsupported
}

/// The iOS part of an `InputSimStatus`, before a trigger and a seq are added.
public struct SimStatusReport: Equatable {
    public var status: SimReportStatus
    public var iosAuthStatus: String
    public var iosHint: String?
    public var fresh: Bool
    public var permissionPrompted: Bool
    public var checkDate: Int32

    public init(status: SimReportStatus, iosAuthStatus: String, iosHint: String?, fresh: Bool, permissionPrompted: Bool, checkDate: Int32) {
        self.status = status
        self.iosAuthStatus = iosAuthStatus
        self.iosHint = iosHint
        self.fresh = fresh
        self.permissionPrompted = permissionPrompted
        self.checkDate = checkDate
    }
}

private func simHintString(_ hint: SimHint) -> String {
    switch hint {
    case .availableHigh:
        return "available_high"
    case .availableLow:
        return "available_low"
    case .unavailableHigh:
        return "unavailable_high"
    case .unavailableLow:
        return "unavailable_low"
    }
}

/// The report of a check (spec B.1), or nil when iOS threw.
public func simStatusReport(_ observation: SimCheckObservation) -> SimStatusReport? {
    guard let authorization = observation.authorization else {
        return nil
    }
    let status: SimReportStatus
    let iosAuthStatus: String
    var iosHint: String?
    switch authorization {
    case .authorized:
        iosAuthStatus = "authorized"
        if let hint = observation.hint {
            iosHint = simHintString(hint)
            switch hint {
            case .availableHigh, .availableLow:
                status = .matched
            case .unavailableHigh, .unavailableLow:
                status = .unsupported
            }
        } else {
            status = .unsupported
        }
    case .notAuthorized:
        iosAuthStatus = "not_determined"
        status = .noPermission
    case .restricted:
        iosAuthStatus = "restricted"
        status = .unsupported
    case .notSupported:
        iosAuthStatus = "not_supported"
        status = .unsupported
    }
    return SimStatusReport(
        status: status,
        iosAuthStatus: iosAuthStatus,
        iosHint: iosHint,
        fresh: observation.interactive,
        permissionPrompted: observation.interactive && observation.authorizationBefore == .notAuthorized,
        checkDate: observation.checkDate
    )
}

/// Whether a check calls iOS's `requestAuthorization`: every interactive one, whatever iOS has cached (spec C: `fresh`
/// means a live check, and `requestAuthorization` is what matches the number against the device's plan, also when
/// already authorized or after an earlier match failed). A routine check never does: only a tap may prompt.
public func simCheckRequestsAuthorization(interactive: Bool, cached: SimAuthorization) -> Bool {
    return interactive
}

/// A report's log line (spec O): its status, trigger, seq, `fresh` and iOS's fields; never the number.
public func simStatusReportLogDescription(_ report: SimStatusReport, trigger: SimReportTrigger, seq: Int64) -> String {
    let status: String
    switch report.status {
    case .matched:
        status = "matched"
    case .noPermission:
        status = "no_permission"
    case .unsupported:
        status = "unsupported"
    }
    return "status=\(status) trigger=\(trigger.rawValue) seq=\(seq) fresh=\(report.fresh ? 1 : 0) prompted=\(report.permissionPrompted ? 1 : 0) ios_auth=\(report.iosAuthStatus) ios_hint=\(report.iosHint ?? "-") check_date=\(report.checkDate)"
}

/// Whether a check may confirm a native binding: matched, and live (spec F, §8).
public func simIsNativeEligible(_ observation: SimCheckObservation) -> Bool {
    guard observation.interactive, let report = simStatusReport(observation) else {
        return false
    }
    return report.status == .matched
}
