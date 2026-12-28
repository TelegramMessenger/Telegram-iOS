#if RUST_REFERENCE
import Foundation

func observeLinkedPendingSendManagerOutcomes(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedPendingSendManager(input, host: host)
}
#endif
