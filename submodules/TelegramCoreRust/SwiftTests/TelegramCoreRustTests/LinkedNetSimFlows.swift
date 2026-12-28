#if RUST_REFERENCE
import Foundation

func observeLinkedNetSimFlows(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return try observeLinkedNetSimBind(input, host: host)
}
#endif
