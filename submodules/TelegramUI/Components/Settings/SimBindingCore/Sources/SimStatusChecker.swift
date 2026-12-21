import Foundation
import UIKit
import CoreTelephony
import SwiftSignalKit
import TelegramCore
import SimBindRules

/// iOS's check of a phone number's cellular plan (`CTCellularPlanStatus`, iOS 27), as Debug Settings' SIM Plan Check
/// measured it on iOS 27.2.1:
/// - It needs no entitlement (the UPI calls of the same class do).
/// - iOS offers it per number: Indian (+91) numbers were `notAuthorized` (a prompt can be requested), UAE, UK and US
///   numbers `restricted`.
/// - `requestAuthorization` first matches the number against the device's plan: a +91 number not on the device got a
///   system alert "Unable to Verify Phone Number" and `notSupported`.
/// - Before authorization the hint reads `unavailable`/`high` for every number, so it is read only once authorized.
public enum SimPlanStatus {
    /// "+", then digits only; nil unless it is a plausible E.164 number.
    public static func normalizedPhoneNumber(_ value: String) -> String? {
        let digits = value.filter(\.isNumber)
        guard (8 ... 15).contains(digits.count) else {
            return nil
        }
        return "+" + digits
    }

    /// The country code's first digits and the last two: enough to tell numbers apart in a report or log, not to read
    /// one.
    public static func maskedPhoneNumber(_ number: String) -> String {
        let digits = Array(number.filter(\.isNumber))
        guard digits.count > 4 else {
            return "+" + String(repeating: "•", count: digits.count)
        }
        return "+" + String(digits.prefix(2)) + String(repeating: "•", count: digits.count - 4) + String(digits.suffix(2))
    }

    /// Whether iOS has the check (or, in DEBUG builds, its simulation is on).
    public static var isAvailable: Bool {
        #if DEBUG
        if SimBindingCoreDebug.simulatedCheck != nil {
            return true
        }
        #endif
        if #available(iOS 27.0, *) {
            return true
        } else {
            return false
        }
    }

    @available(iOS 27.0, *)
    @MainActor
    public static func authorizationStatus(phoneNumber: String) async throws -> CTCellularPlanStatusAuthorization {
        return try await CTCellularPlanStatus.authorizationStatus(forPhoneNumber: phoneNumber)
    }

    /// May show iOS's prompt: only after a tap.
    @available(iOS 27.0, *)
    @MainActor
    public static func requestAuthorization(phoneNumber: String) async throws -> CTCellularPlanStatusAuthorization {
        return try await CTCellularPlanStatus.requestAuthorization(forPhoneNumber: phoneNumber)
    }

    @available(iOS 27.0, *)
    @MainActor
    public static func hint(phoneNumber: String) async throws -> (CTCellularPlanStatusAvailability, CTCellularPlanStatusAvailabilityConfidence) {
        return try await CTCellularPlanStatus.hint(forPhoneNumber: phoneNumber)
    }

    @available(iOS 27.0, *)
    static func authorization(_ value: CTCellularPlanStatusAuthorization) -> SimAuthorization {
        switch value {
        case .notAuthorized:
            return .notAuthorized
        case .authorized:
            return .authorized
        case .restricted:
            return .restricted
        case .notSupported:
            return .notSupported
        @unknown default:
            return .notSupported
        }
    }

    @available(iOS 27.0, *)
    static func hint(_ value: (CTCellularPlanStatusAvailability, CTCellularPlanStatusAvailabilityConfidence)) -> SimHint {
        let available = value.0 == .available
        let high = value.1 == .high
        switch (available, high) {
        case (true, true):
            return .availableHigh
        case (true, false):
            return .availableLow
        case (false, true):
            return .unavailableHigh
        case (false, false):
            return .unavailableLow
        }
    }

    /// One check: the cached authorization, then, when `interactive`, `requestAuthorization` whatever was cached (it
    /// matches the number against the device's plan, so the check is live: `simCheckRequestsAuthorization`), then the
    /// hint once authorized. A throwing authorization call leaves `authorization` nil (nothing is reported); a throwing
    /// hint leaves the hint nil.
    @available(iOS 27.0, *)
    @MainActor
    static func observe(phoneNumber: String, interactive: Bool) async -> SimCheckObservation {
        let checkDate = Int32(Date().timeIntervalSince1970)
        var authorization: SimAuthorization?
        var authorizationBefore: SimAuthorization?
        do {
            let value = SimPlanStatus.authorization(try await SimPlanStatus.authorizationStatus(phoneNumber: phoneNumber))
            authorizationBefore = value
            authorization = value
        } catch let error {
            Logger.shared.log("SimBind", "check: status failed: \((error as NSError).domain) \((error as NSError).code)")
            return SimCheckObservation(authorization: nil, authorizationBefore: nil, hint: nil, interactive: interactive, checkDate: checkDate)
        }
        if let cached = authorizationBefore, simCheckRequestsAuthorization(interactive: interactive, cached: cached) {
            do {
                authorization = SimPlanStatus.authorization(try await SimPlanStatus.requestAuthorization(phoneNumber: phoneNumber))
            } catch let error {
                Logger.shared.log("SimBind", "check: request failed: \((error as NSError).domain) \((error as NSError).code)")
                return SimCheckObservation(authorization: nil, authorizationBefore: authorizationBefore, hint: nil, interactive: interactive, checkDate: checkDate)
            }
        }
        var hint: SimHint?
        if authorization == .authorized {
            do {
                hint = SimPlanStatus.hint(try await SimPlanStatus.hint(phoneNumber: phoneNumber))
            } catch let error {
                Logger.shared.log("SimBind", "check: hint failed: \((error as NSError).domain) \((error as NSError).code)")
            }
        }
        return SimCheckObservation(authorization: authorization, authorizationBefore: authorizationBefore, hint: hint, interactive: interactive, checkDate: checkDate)
    }
}

/// The app's SIM check for TelegramCore (`setSimStatusChecker`, the main app only), on the main queue. Only
/// `interactive: true` (a tap) may show iOS's prompt.
public final class SimStatusChecker: SimStatusChecking {
    private let presentDebugPermissionAlert: (@escaping (Bool) -> Void) -> Void

    /// `presentDebugPermissionAlert` (DEBUG builds' simulation) shows the stand-in for iOS's prompt and answers Allow
    /// (true) or Don't Allow.
    public init(presentDebugPermissionAlert: @escaping (@escaping (Bool) -> Void) -> Void) {
        self.presentDebugPermissionAlert = presentDebugPermissionAlert
    }

    public var isAvailable: Bool {
        return SimPlanStatus.isAvailable
    }

    public func check(phoneNumber: String, interactive: Bool) -> Signal<SimCheckObservation, NoError> {
        let presentDebugPermissionAlert = self.presentDebugPermissionAlert
        return Signal { subscriber in
            let finished = Atomic<Bool>(value: false)
            let complete: (SimCheckObservation) -> Void = { observation in
                if !finished.swap(true) {
                    subscriber.putNext(observation)
                    subscriber.putCompletion()
                }
            }
            Queue.mainQueue().async {
                if finished.with({ $0 }) {
                    return
                }
                let checkDate = Int32(Date().timeIntervalSince1970)
                #if DEBUG
                if let simulated = SimBindingCoreDebug.simulatedCheck {
                    let answer = simulated.answer
                    if interactive && answer.authorization == .notAuthorized {
                        presentDebugPermissionAlert({ allowed in
                            if allowed {
                                SimBindingCoreDebug.simulatedCheck = .availableHigh
                                complete(SimCheckObservation(authorization: .authorized, authorizationBefore: .notAuthorized, hint: .availableHigh, interactive: true, checkDate: checkDate))
                            } else {
                                complete(SimCheckObservation(authorization: .notAuthorized, authorizationBefore: .notAuthorized, hint: nil, interactive: true, checkDate: checkDate))
                            }
                        })
                    } else {
                        complete(SimCheckObservation(authorization: answer.authorization, authorizationBefore: answer.authorization, hint: answer.hint, interactive: interactive, checkDate: checkDate))
                    }
                    return
                }
                #else
                let _ = presentDebugPermissionAlert
                #endif
                guard #available(iOS 27.0, *), let number = SimPlanStatus.normalizedPhoneNumber(phoneNumber) else {
                    complete(SimCheckObservation(authorization: nil, authorizationBefore: nil, hint: nil, interactive: interactive, checkDate: checkDate))
                    return
                }
                Task { @MainActor in
                    let observation = await SimPlanStatus.observe(phoneNumber: number, interactive: interactive)
                    complete(observation)
                }
            }
            return ActionDisposable {
                let _ = finished.swap(true)
            }
        }
    }
}
