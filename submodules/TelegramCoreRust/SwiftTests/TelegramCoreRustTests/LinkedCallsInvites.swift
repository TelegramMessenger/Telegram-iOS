#if RUST_REFERENCE
import Foundation

func observeLinkedCallsInvites(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try linkedCallSessionScenario(input, host: host)
}
#endif
