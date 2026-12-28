#if RUST_REFERENCE
import Foundation

func observeLinkedCallsLifecycle(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedCallsJoin(input, host: host)
}
#endif
