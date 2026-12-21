import Foundation
import SwiftSignalKit
import SimBindRules
internal import TelegramApi

/// SIM binding (India), Part 3: the device's check of the account's SIM. The app supplies it (iOS 27's
/// `CTCellularPlanStatus`); TelegramCore never imports CoreTelephony.
public protocol SimStatusChecking: AnyObject {
    /// False below iOS 27, where there is nothing to check.
    var isAvailable: Bool { get }
    /// One check of `phoneNumber`. `interactive` only after a tap: it may then show iOS's permission prompt
    /// (`requestAuthorization`); otherwise it reads the cached authorization and asks nothing.
    func check(phoneNumber: String, interactive: Bool) -> Signal<SimCheckObservation, NoError>
}

private let simStatusCheckerValue = Atomic<SimStatusChecking?>(value: nil)

/// Sets the process's checker: the main app at launch; extensions never do, and nothing then reports.
public func setSimStatusChecker(_ checker: SimStatusChecking?) {
    let _ = simStatusCheckerValue.swap(checker)
}

func currentSimStatusChecker() -> SimStatusChecking? {
    return simStatusCheckerValue.with { $0 }
}

/// The wire form of one report: `fresh` (bit 0), `ios_auth_status` (bit 6), `ios_hint` (bit 7), `permission_prompted`
/// (bit 8); nothing Android's (`matched_subscription_id`, `slots`, `active_subscription_count`, `env`). Built once per
/// `seq`: a retry sends these same bytes. Logs what it builds (spec O: status, trigger, seq, `fresh`, iOS's fields).
func makeInputSimStatus(_ report: SimStatusReport, trigger: SimReportTrigger, seq: Int64) -> Api.InputSimStatus {
    Logger.shared.log("SimBind", "status \(simStatusReportLogDescription(report, trigger: trigger, seq: seq))")
    var flags: Int32 = 1 << 6
    if report.fresh {
        flags |= 1 << 0
    }
    if report.iosHint != nil {
        flags |= 1 << 7
    }
    if report.permissionPrompted {
        flags |= 1 << 8
    }
    let status: Api.SimMatchStatus
    switch report.status {
    case .matched:
        status = .simMatchStatusMatched
    case .noPermission:
        status = .simMatchStatusNoPermission
    case .unsupported:
        status = .simMatchStatusUnsupported
    }
    return .inputSimStatus(.init(flags: flags, status: status, trigger: trigger.rawValue, seq: seq, checkDate: report.checkDate, matchedSubscriptionId: nil, slots: nil, activeSubscriptionCount: nil, env: nil, iosAuthStatus: report.iosAuthStatus, iosHint: report.iosHint))
}
