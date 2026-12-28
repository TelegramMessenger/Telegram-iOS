#if RUST_REFERENCE
import Foundation

func observeLinkedHistoryFillPages(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedHistoryFill(input, host: host)
}
#endif
