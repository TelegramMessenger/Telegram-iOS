#if RUST_REFERENCE
import Foundation

func observeLinkedHistoryFillRefs(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedHistoryFill(input, host: host)
}
#endif
