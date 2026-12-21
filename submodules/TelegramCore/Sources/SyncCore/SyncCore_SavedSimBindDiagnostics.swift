import Foundation
import Postbox
import SwiftSignalKit
import SimBindRules

/// SIM binding (India), Part 4: the account's diagnostics queue (`PreferencesKeys.simBindDiagnostics`), with what its
/// events are read from (the last server outcome, the last fresh state's date, a flood wait, the sign-in marker, the
/// open episode). It lives in the account's Postbox, so a logout's events go before `auth.logOut` and a new sign-in starts
/// with an empty queue.
///
/// The entry holds the queue's JSON: Postbox's encoder has no single-value container (it traps on one), and the rules'
/// raw-value enums encode through one.
private struct SavedSimBindDiagnostics: Codable {
    var json: Data
}

private func currentSimBindDiagnosticsQueue(transaction: Transaction) -> SimDiagnosticsQueue {
    guard let saved = transaction.getPreferencesEntry(key: PreferencesKeys.simBindDiagnostics)?.get(SavedSimBindDiagnostics.self), let queue = try? JSONDecoder().decode(SimDiagnosticsQueue.self, from: saved.json) else {
        return SimDiagnosticsQueue()
    }
    return queue
}

/// The account's diagnostics queue, once. An absent or undecodable entry reads as an empty queue.
func simBindDiagnosticsQueue(postbox: Postbox) -> Signal<SimDiagnosticsQueue, NoError> {
    return postbox.transaction { transaction -> SimDiagnosticsQueue in
        return currentSimBindDiagnosticsQueue(transaction: transaction)
    }
}

/// Rewrites the queue in one transaction and returns what it wrote.
func updateSimBindDiagnosticsQueue(postbox: Postbox, _ f: @escaping (SimDiagnosticsQueue) -> SimDiagnosticsQueue) -> Signal<SimDiagnosticsQueue, NoError> {
    return postbox.transaction { transaction -> SimDiagnosticsQueue in
        return updateSimBindDiagnosticsQueue(transaction: transaction, f)
    }
}

@discardableResult
func updateSimBindDiagnosticsQueue(transaction: Transaction, _ f: (SimDiagnosticsQueue) -> SimDiagnosticsQueue) -> SimDiagnosticsQueue {
    let updated = f(currentSimBindDiagnosticsQueue(transaction: transaction))
    if let json = try? JSONEncoder().encode(updated) {
        transaction.setPreferencesEntry(key: PreferencesKeys.simBindDiagnostics, value: PreferencesEntry(SavedSimBindDiagnostics(json: json)))
    }
    return updated
}
