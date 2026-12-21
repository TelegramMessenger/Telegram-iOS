import Foundation

/// What a server error leads to (spec F's tables, §15).
public enum SimBindErrorAction: Equatable {
    case floodWait(seconds: Int32)
    case notInScope
    case mobileRequired
    /// That way is off for this process: native continues as SMS, SMS leaves the code.
    case unavailable
    case nativeRejected
    case strongPrimaryExists
    case storeFailed
    case senderMismatch
    case tokenInvalid
    case invalidCode
    case codeExpired
    case statusInvalid
    /// An outbound confirmation's other answers: the SMS may still be on its way.
    case keepPolling
    case failed
}

public func simBindErrorAction(flow: SimBindFlowKind, error: String) -> SimBindErrorAction {
    if error.hasPrefix("FLOOD_WAIT_"), let seconds = Int32(error.dropFirst("FLOOD_WAIT_".count)) {
        return .floodWait(seconds: seconds)
    }
    switch error {
    case "SIM_BIND_NOT_IN_SCOPE":
        return .notInScope
    case "SIM_BIND_MOBILE_REQUIRED":
        return .mobileRequired
    case "SIM_BIND_UNAVAILABLE":
        return .unavailable
    case "SIM_BIND_NATIVE_REJECTED":
        return .nativeRejected
    case "SIM_BIND_STRONG_PRIMARY_EXISTS":
        return .strongPrimaryExists
    case "SIM_BIND_STORE_FAILED":
        return .storeFailed
    case "SIM_BIND_SENDER_MISMATCH":
        return .senderMismatch
    case "SIM_BIND_TOKEN_INVALID":
        return .tokenInvalid
    case "SIM_BIND_STATUS_INVALID":
        return .statusInvalid
    case "PHONE_CODE_INVALID", "PHONE_CODE_EMPTY":
        return .invalidCode
    case "PHONE_CODE_EXPIRED":
        return .codeExpired
    default:
        return flow == .outbound ? .keepPolling : .failed
    }
}
