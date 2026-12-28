#if RUST_REFERENCE
import Foundation

func observeLinkedSecretOutUpdates(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedSecretOutLifecycle(input, host: host)
}
#endif
