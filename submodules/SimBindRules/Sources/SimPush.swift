import Foundation

/// The silent push that asks the main device to check (§13): `loc_key` (or `loc-key`) `VERIFICATION` with
/// `custom.sim_bind` 1, in the decrypted payload.
public func simBindIsVerificationPush(_ payload: [AnyHashable: Any]) -> Bool {
    let locKey = (payload["loc_key"] as? String) ?? (payload["loc-key"] as? String)
    guard locKey == "VERIFICATION", let custom = payload["custom"] as? [AnyHashable: Any] else {
        return false
    }
    switch custom["sim_bind"] {
    case let value as Int:
        return value == 1
    case let value as Double:
        return value == 1.0
    case let value as String:
        return value == "1"
    case let value as NSNumber:
        return value.intValue == 1
    default:
        return false
    }
}
