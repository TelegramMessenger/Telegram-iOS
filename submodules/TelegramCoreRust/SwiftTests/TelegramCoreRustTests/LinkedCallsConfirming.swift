#if RUST_REFERENCE
import Foundation

func observeLinkedCallsConfirming(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try linkedCallSessionScenario(input, host: host)
}
#endif
