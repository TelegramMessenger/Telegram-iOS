import Foundation
import Postbox
import SwiftSignalKit


private let phoneNumberKeyPrefix: ValueBoxKey = {
    let result = ValueBoxKey(length: 1)
    result.setInt8(0, value: 0)
    return result
}()

enum TelegramDeviceContactImportIdentifier: Hashable, Comparable, Equatable {
    case phoneNumber(DeviceContactNormalizedPhoneNumber)
    
    init?(key: ValueBoxKey) {
        if key.length < 2 {
            return nil
        }
        switch key.getInt8(0) {
            case 0:
                guard let string = key.substringValue(1 ..< key.length) else {
                    return nil
                }
                self = .phoneNumber(DeviceContactNormalizedPhoneNumber(rawValue: string))
            default:
                return nil
        }
    }
    
    var key: ValueBoxKey {
        switch self {
            case let .phoneNumber(number):
                
                let numberKey = ValueBoxKey(number.rawValue)
                return phoneNumberKeyPrefix + numberKey
        }
    }
    
    static func <(lhs: TelegramDeviceContactImportIdentifier, rhs: TelegramDeviceContactImportIdentifier) -> Bool {
        switch lhs {
            case let .phoneNumber(lhsNumber):
                switch rhs {
                    case let .phoneNumber(rhsNumber):
                        return lhsNumber.rawValue < rhsNumber.rawValue
                }
        }
    }
}

/// The user the server matched a device phone number to when the app last imported it; nil when
/// it matched nobody, is waiting for a retry, or was never imported (contact sync is off, or has
/// not run since the number was saved).
///
/// `number` is the number exactly as the device stores it (`CNPhoneNumber.stringValue`), because
/// that is what the app imports and keys the record by. A national-format number ("600 00 00 00")
/// is only meaningful in the account's own country, and it is the server that reads it that way,
/// so this record is the one mapping from such a number to a user that the device can trust.
public func deviceContactImportedPeerId(transaction: Transaction, number: DeviceContactNormalizedPhoneNumber) -> PeerId? {
    guard let value = transaction.getDeviceContactImportInfo(TelegramDeviceContactImportIdentifier.phoneNumber(number).key) as? TelegramDeviceContactImportedData, case let .imported(_, _, peerId) = value else {
        return nil
    }
    return peerId
}

/// The device contact (a `CNContact` identifier) contact sync imported each user from: the reverse of the
/// import records, which are keyed by the number as the device stores it. One scan of
/// the records builds it, and it is kept until this process writes them (`getDeviceContactImportInfoVersion`;
/// only the app's contact sync writes them, so an extension's index can miss a sync the app runs meanwhile), so
/// that a message donation, made on every send to a contact, does not scan them.
final class DeviceContactLocalIdentifierIndex {
    private struct Built {
        let version: Int
        let localIdentifiers: [PeerId: String]
        let allLocalIdentifiers: [PeerId: [String]]
    }

    private let built = Atomic<Built?>(value: nil)

    func localIdentifiers(transaction: Transaction) -> [PeerId: String] {
        return self.build(transaction: transaction).localIdentifiers
    }

    /// Every device contact each user was imported from, in identifier order: the first is the one `localIdentifiers`
    /// names. A number saved on several cards keeps a different subset of them from one launch to the next (contact
    /// sync collects them while walking a dictionary), but always the smallest, so naming the smallest names the same
    /// card at every launch.
    func allLocalIdentifiers(transaction: Transaction) -> [PeerId: [String]] {
        return self.build(transaction: transaction).allLocalIdentifiers
    }

    private func build(transaction: Transaction) -> Built {
        let version = transaction.getDeviceContactImportInfoVersion()
        if let built = self.built.with({ $0 }), built.version == version {
            return built
        }
        var allLocalIdentifiers: [PeerId: [String]] = [:]
        transaction.enumerateDeviceContactImportInfoItems({ _, value in
            guard let value = value as? TelegramDeviceContactImportedData else {
                return true
            }
            switch value {
            case let .imported(data, _, peerId):
                if let peerId, !data.localIdentifiers.isEmpty {
                    var current = allLocalIdentifiers[peerId] ?? []
                    for localIdentifier in data.localIdentifiers where !current.contains(localIdentifier) {
                        current.append(localIdentifier)
                    }
                    allLocalIdentifiers[peerId] = current
                }
            case .retryLater:
                break
            }
            return true
        })
        var localIdentifiers: [PeerId: String] = [:]
        for (peerId, identifiers) in allLocalIdentifiers {
            let sorted = identifiers.sorted()
            allLocalIdentifiers[peerId] = sorted
            if let first = sorted.first {
                localIdentifiers[peerId] = first
            }
        }
        let built = Built(version: version, localIdentifiers: localIdentifiers, allLocalIdentifiers: allLocalIdentifiers)
        let _ = self.built.swap(built)
        return built
    }
}

/// The index's lists (`allLocalIdentifiers`), read again after each `importRecordsUpdated` and emitted when they
/// changed: what a donation naming a user's device contact must follow, since a device contact deleted and saved
/// again is imported under a new identifier. Nothing is read before the first sync: the scan stays off the account's
/// launch, and every sync, the first of a launch included, ends with `importRecordsUpdated`.
func deviceContactLocalIdentifierUpdates(postbox: Postbox, index: DeviceContactLocalIdentifierIndex, importRecordsUpdated: Signal<Void, NoError>) -> Signal<[PeerId: [String]], NoError> {
    return importRecordsUpdated
    |> mapToSignal { _ -> Signal<[PeerId: [String]], NoError> in
        return postbox.transaction { transaction -> [PeerId: [String]] in
            return index.allLocalIdentifiers(transaction: transaction)
        }
    }
    |> distinctUntilChanged
}

func _internal_deviceContactsImportedByCount(postbox: Postbox, contacts: [(String, [DeviceContactNormalizedPhoneNumber])]) -> Signal<[String: Int32], NoError> {
    return postbox.transaction { transaction -> [String: Int32] in
        var result: [String: Int32] = [:]
        for (id, numbers) in contacts {
            var maxCount: Int32 = 0
            for number in numbers {
                if let value = transaction.getDeviceContactImportInfo(TelegramDeviceContactImportIdentifier.phoneNumber(number).key) as? TelegramDeviceContactImportedData, case let .imported(_, importedByCount, _) = value {
                    maxCount = max(maxCount, importedByCount)
                }
            }
            if maxCount != 0 {
                result[id] = maxCount
            }
        }
        return result
    }
}
