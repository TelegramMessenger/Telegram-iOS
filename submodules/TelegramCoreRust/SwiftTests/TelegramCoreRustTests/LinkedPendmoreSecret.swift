#if RUST_REFERENCE
import Foundation

func observeLinkedPendmoreSecret(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedPendmoreMedia(input, host: host)
}
#endif
