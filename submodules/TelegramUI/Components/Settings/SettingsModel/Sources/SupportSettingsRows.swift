import Foundation

/// A support account's Settings list, as the old Settings screen shows it (`PeerInfoSettingsItems.swift`): Add Contact
/// in My Profile's place, Support Settings after Data and Storage, Log Out at the end, and no personal rows.
func applySupportSettingsRows(_ rows: inout [SettingsSection: [SettingsRow]]) {
    rows[.edit] = nil
    if rows[.accounts] == nil {
        rows[.accounts] = [.addAccount]
    }
    rows[.myProfile] = [.addContact]
    rows[.wallet] = nil
    rows[.apps] = nil
    rows[.shortcuts]?.removeAll(where: { row in
        switch row {
        case .savedMessages, .recentCalls, .contacts:
            return true
        default:
            return false
        }
    })
    if let index = rows[.advanced]?.firstIndex(of: .dataAndStorage) {
        rows[.advanced]?.insert(.supportSettings, at: index + 1)
    }
    rows[.payment]?.removeAll(where: { row in
        switch row {
        case .stars, .sendGift:
            return true
        default:
            return false
        }
    })
    rows[.support]?.removeAll(where: { $0 == .askQuestion })
    rows[.logout] = [.logOut]
}
