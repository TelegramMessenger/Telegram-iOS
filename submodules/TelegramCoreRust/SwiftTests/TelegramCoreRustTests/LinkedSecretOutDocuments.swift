#if RUST_REFERENCE
import Foundation

func observeLinkedSecretOutDocuments(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedSecretOutMessages(input, host: host)
}
#endif
