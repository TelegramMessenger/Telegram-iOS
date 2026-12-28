#if RUST_REFERENCE
import Foundation

func observeLinkedHistoryMoreValidation(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedHistoryValidation(input, host: host)
}
#endif
