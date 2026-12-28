#if RUST_REFERENCE
import Foundation

func observeLinkedHistoryMoreChatList(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try observeLinkedHistoryReset(input, host: host)
}
#endif
