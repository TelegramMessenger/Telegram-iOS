import Foundation
import Postbox
import SwiftSignalKit
import SimBindRules

/// SIM binding (India), Part 3: the account's lineage of SIM status reports (`PreferencesKeys.simBindLineage`). It lives
/// in the account's Postbox, so its lifetime is the auth key's: a logout or a reinstall starts a new lineage, as the
/// server's doc (§4) wants. Kept apart from `SavedSimBindState`, which every state overwrites whole.
struct SavedSimBindLineage: Codable, Equatable {
    /// The last `InputSimStatus.seq` allocated (allocation writes it before the payload is built).
    var lastSeq: Int64?
    /// The last due `next_check` a routine report was sent for: one report per value.
    var handledDueToken: Int32?
    /// When the last routine report was answered: launch and return to the app share a one-hour floor from it.
    var lastRoutineReportAt: Int32?

    init(lastSeq: Int64? = nil, handledDueToken: Int32? = nil, lastRoutineReportAt: Int32? = nil) {
        self.lastSeq = lastSeq
        self.handledDueToken = handledDueToken
        self.lastRoutineReportAt = lastRoutineReportAt
    }
}

private func currentSimBindLineage(transaction: Transaction) -> SavedSimBindLineage {
    return transaction.getPreferencesEntry(key: PreferencesKeys.simBindLineage)?.get(SavedSimBindLineage.self) ?? SavedSimBindLineage()
}

/// The account's lineage, once.
func simBindLineage(postbox: Postbox) -> Signal<SavedSimBindLineage, NoError> {
    return postbox.transaction { transaction -> SavedSimBindLineage in
        return currentSimBindLineage(transaction: transaction)
    }
}

func updateSimBindLineage(postbox: Postbox, _ f: @escaping (SavedSimBindLineage) -> SavedSimBindLineage) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> Void in
        let updated = f(currentSimBindLineage(transaction: transaction))
        transaction.setPreferencesEntry(key: PreferencesKeys.simBindLineage, value: PreferencesEntry(updated))
    }
    |> ignoreValues
}

/// A new `seq` for one new check (§4): one transaction reads the lineage and the saved state's `last_seq`, takes
/// `simBindNextSeq` with the last fresh state's `last_seq` and the clock, and writes it before returning it, so a seq is
/// never handed out twice, across processes and relaunches too.
func allocateSimBindSeq(postbox: Postbox, freshLastSeq: Int64?, nowMilliseconds: Int64) -> Signal<Int64, NoError> {
    return postbox.transaction { transaction -> Int64 in
        var lineage = currentSimBindLineage(transaction: transaction)
        let savedLastSeq = transaction.getPreferencesEntry(key: PreferencesKeys.simBindState)?.get(SavedSimBindState.self)?.lastSeq
        let serverLastSeq: Int64?
        switch (savedLastSeq, freshLastSeq) {
        case let (saved?, fresh?):
            serverLastSeq = max(saved, fresh)
        case let (saved, fresh):
            serverLastSeq = saved ?? fresh
        }
        let seq = simBindNextSeq(stored: lineage.lastSeq, serverLastSeq: serverLastSeq, nowMilliseconds: nowMilliseconds)
        lineage.lastSeq = seq
        transaction.setPreferencesEntry(key: PreferencesKeys.simBindLineage, value: PreferencesEntry(lineage))
        return seq
    }
}
