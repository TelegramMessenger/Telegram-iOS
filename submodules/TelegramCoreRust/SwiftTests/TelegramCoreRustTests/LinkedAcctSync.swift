#if RUST_REFERENCE
import Foundation

func observeLinkedAcctSync(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedAcctState(input, host: host)
}
#endif
