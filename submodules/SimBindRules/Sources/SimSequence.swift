import Foundation

/// The next sequence number of the account's lineage (spec B.2, §4): the largest of the stored value + 1, the server's
/// `last_seq` + 1 and the clock in milliseconds, at least 1. Before a first bind it is the clock; after a clock rollback
/// the stored value + 1; with the store lost, past both the server's value and the clock.
public func simBindNextSeq(stored: Int64?, serverLastSeq: Int64?, nowMilliseconds: Int64) -> Int64 {
    var result: Int64 = max(1, nowMilliseconds)
    if let stored {
        result = max(result, stored + 1)
    }
    if let serverLastSeq {
        result = max(result, serverLastSeq + 1)
    }
    return result
}
