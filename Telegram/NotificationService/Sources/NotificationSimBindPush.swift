import Foundation
import SimBindRules

/// SIM binding (Part 3, spec M): the server's silent push that asks the main device to check its SIM (`loc_key` or
/// `loc-key` `VERIFICATION` with `custom.sim_bind` 1, in the decrypted payload). The extension drops it, with no
/// content, so an alert-type delivery never shows as a message; the main app makes the report when it receives it.
func notificationServiceDropsSimBindPush(_ payload: [AnyHashable: Any]) -> Bool {
    return simBindIsVerificationPush(payload)
}
