#if RUST_REFERENCE
import Foundation

func observeLinkedNetTelemetryStore(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return try observeLinkedNetTelemetry(input, host: host)
}
#endif
