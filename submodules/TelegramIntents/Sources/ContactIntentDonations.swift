import Foundation
import TelegramCore
import SwiftSignalKit

/// A donation that names a user's device contact (`INPerson.contactIdentifier`).
enum ContactIntentDonationKind: String, Codable {
    /// `donateSendMessageIntent` for a message sent in a chat: the Contacts app's Message button.
    case sendMessage
    /// `donateSendMessageIntent` for a message shared, the only one donated while the intents settings ask for
    /// shared chats only, so it is donated again as one.
    case shareMessage
    /// `donateStartCallIntent`: the Contacts app's Call button.
    case startCall
}

/// The device contact the latest donation of `kind` for a user named. The system's interaction store cannot be
/// read back, and a device contact deleted and saved again gets a new identifier, which the donations made
/// before do not name, so the app keeps this to know which donations to make again (#347).
struct ContactIntentDonationRecord: Codable, Equatable {
    var kind: ContactIntentDonationKind
    var accountPeerId: Int64
    var peerId: Int64
    var localContactIdentifier: String?
    var timestamp: Double

    init(kind: ContactIntentDonationKind, accountPeerId: Int64, peerId: Int64, localContactIdentifier: String?, timestamp: Double) {
        self.kind = kind
        self.accountPeerId = accountPeerId
        self.peerId = peerId
        self.localContactIdentifier = localContactIdentifier
        self.timestamp = timestamp
    }
}

/// The records of `accountPeerId` whose user has device contacts now (`localContactIdentifiers`, every card a user was
/// imported from), none of them the one their donation named. A user without one now keeps its record: deleting a
/// card and saving it again reaches contact sync as two changes, and only the second names the card to donate. A
/// number saved on several cards keeps a different subset of them from one launch to the next, but always the
/// smallest, which is the one a donation names, so a record naming any card still listed stays as it is.
func contactIntentDonationsToRefresh(records: [ContactIntentDonationRecord], accountPeerId: EnginePeer.Id, localContactIdentifiers: [EnginePeer.Id: [String]]) -> [ContactIntentDonationRecord] {
    return records.filter { record in
        guard record.accountPeerId == accountPeerId.toInt64(), let current = localContactIdentifiers[EnginePeer.Id(record.peerId)], !current.isEmpty else {
            return false
        }
        guard let named = record.localContactIdentifier else {
            return true
        }
        return !current.contains(named)
    }
}

/// The donation records, kept in the app's user defaults, at most `maxCount` of them (the oldest go first). Only the
/// app writes them and refreshes donations (`donateSendMessageIntent` records in the main app only), so what an
/// extension donates (the share extension's messages) is not followed.
public final class ContactIntentDonationLedger {
    public static let shared = ContactIntentDonationLedger(defaults: UserDefaults.standard)

    private static let key = "TelegramIntents.contactIntentDonations"

    private let defaults: UserDefaults
    private let maxCount: Int
    private let lock = NSLock()
    private var loaded: [ContactIntentDonationRecord]?

    init(defaults: UserDefaults, maxCount: Int = 256) {
        self.defaults = defaults
        self.maxCount = maxCount
    }

    private func load() -> [ContactIntentDonationRecord] {
        if let loaded = self.loaded {
            return loaded
        }
        var records: [ContactIntentDonationRecord] = []
        if let data = self.defaults.data(forKey: ContactIntentDonationLedger.key) {
            records = (try? JSONDecoder().decode([ContactIntentDonationRecord].self, from: data)) ?? []
        }
        self.loaded = records
        return records
    }

    private func store(_ records: [ContactIntentDonationRecord]) {
        self.loaded = records
        if records.isEmpty {
            self.defaults.removeObject(forKey: ContactIntentDonationLedger.key)
        } else if let data = try? JSONEncoder().encode(records) {
            self.defaults.set(data, forKey: ContactIntentDonationLedger.key)
        }
    }

    private func update(_ f: (inout [ContactIntentDonationRecord]) -> Void) {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        var records = self.load()
        let previous = records
        f(&records)
        if records != previous {
            self.store(records)
        }
    }

    var records: [ContactIntentDonationRecord] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.load()
    }

    func recordDonation(kind: ContactIntentDonationKind, accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id, localContactIdentifier: String?, timestamp: Double = Date().timeIntervalSince1970) {
        self.update { records in
            // Sending to a chat donates every time: within a day only a changed record is written again.
            if let current = records.first(where: { $0.kind == kind && $0.accountPeerId == accountPeerId.toInt64() && $0.peerId == peerId.toInt64() }), current.localContactIdentifier == localContactIdentifier, timestamp - current.timestamp < 24.0 * 60.0 * 60.0 {
                return
            }
            records.removeAll(where: { $0.kind == kind && $0.accountPeerId == accountPeerId.toInt64() && $0.peerId == peerId.toInt64() })
            records.append(ContactIntentDonationRecord(kind: kind, accountPeerId: accountPeerId.toInt64(), peerId: peerId.toInt64(), localContactIdentifier: localContactIdentifier, timestamp: timestamp))
            if records.count > self.maxCount {
                records.sort(by: { $0.timestamp < $1.timestamp })
                records.removeFirst(records.count - self.maxCount)
            }
        }
    }

    /// `deleteSendMessageIntents` and `deleteAllSendMessageIntents`: what the system no longer has is not donated again.
    /// With `accountPeerId`, that account's only (a refresh dropping a user who is no longer a contact).
    func removeDonations(kinds: Set<ContactIntentDonationKind>, peerId: EnginePeer.Id, accountPeerId: EnginePeer.Id? = nil) {
        self.update { records in
            records.removeAll(where: { record in
                if let accountPeerId, record.accountPeerId != accountPeerId.toInt64() {
                    return false
                }
                return kinds.contains(record.kind) && record.peerId == peerId.toInt64()
            })
        }
    }

    /// A logged out account's records: nothing refreshes them any more.
    public func removeAll(accountPeerId: EnginePeer.Id) {
        self.update { records in
            records.removeAll(where: { $0.accountPeerId == accountPeerId.toInt64() })
        }
    }

    public func removeAll() {
        self.update { records in
            records.removeAll()
        }
    }

    /// The records to donate again (`contactIntentDonationsToRefresh`). Choosing them changes nothing: a donation that
    /// happens writes its record again (`recordDonation`), so one that does not (the chat archived, the intents settings
    /// asking for shared chats only, a passcode set) is tried again on the next contact sync that changes a card, or the
    /// first of the next launch.
    func refreshes(accountPeerId: EnginePeer.Id, localContactIdentifiers: [EnginePeer.Id: [String]]) -> [ContactIntentDonationRecord] {
        return contactIntentDonationsToRefresh(records: self.records, accountPeerId: accountPeerId, localContactIdentifiers: localContactIdentifiers)
    }
}
