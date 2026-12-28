#if RUST_REFERENCE
import Foundation

func observeLinkedLasteSim(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedNetSimBind(input, host: host)
}
#endif
