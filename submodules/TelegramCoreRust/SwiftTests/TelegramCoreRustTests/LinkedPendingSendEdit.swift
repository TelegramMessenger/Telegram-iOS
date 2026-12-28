#if RUST_REFERENCE
import Foundation

func observeLinkedPendingSendEdit(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedPendingSendUpload(input, host: host)
}
#endif
