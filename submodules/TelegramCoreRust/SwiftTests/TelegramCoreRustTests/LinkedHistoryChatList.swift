#if RUST_REFERENCE
import Foundation

func observeLinkedHistoryChatList(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedHistoryReset(input, host: host)
}
#endif
