#if RUST_REFERENCE
import Foundation

func observeLinkedSyncReplayChannels(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try syncReplayRun(input, host: host)
}
#endif
