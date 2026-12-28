#if RUST_REFERENCE
import Foundation

func observeLinkedAcctLogin(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedAcctSessions(input, host: host)
}
#endif
