#if RUST_REFERENCE
import Foundation

func observeLinkedCallsAccepting(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try linkedCallSessionScenario(input, host: host)
}
#endif
