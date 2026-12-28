#if RUST_REFERENCE
import Foundation

func observeLinkedSyncReplayRestarts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try syncReplayRun(input, host: host)
}
#endif
