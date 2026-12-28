#if RUST_REFERENCE
import Foundation

func observeLinkedSyncReplayDifference(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try syncReplayRun(input, host: host)
}
#endif
