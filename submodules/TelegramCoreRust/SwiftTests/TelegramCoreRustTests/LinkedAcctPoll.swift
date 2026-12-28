#if RUST_REFERENCE
import Foundation

func observeLinkedAcctPoll(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedAcctState(input, host: host)
}
#endif
