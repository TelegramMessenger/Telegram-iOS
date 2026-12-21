import Foundation
import SwiftSignalKit
import Postbox
import SimBindRules


func initializedAppSettingsAfterLogin(transaction: Transaction, appVersion: String, syncContacts: Bool) {
    updateAppChangelogState(transaction: transaction, { state in
        var state = state
        state.checkedVersion = appVersion
        state.previousVersion = appVersion
        return state
    })
    transaction.updatePreferencesEntry(key: PreferencesKeys.contactsSettings, { _ in
        return PreferencesEntry(ContactsSettings(synchronizeContacts: syncContacts))
    })
    // SIM binding (India), Part 4: the first check after a sign-in is the `login` diagnostics event (every sign-in path
    // comes through here).
    updateSimBindDiagnosticsQueue(transaction: transaction, { queue in
        var queue = queue
        queue.pendingLogin = true
        return queue
    })
}

