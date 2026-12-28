#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias ContactsFields = [String: Any]

private struct ContactsError: Error {
    let message: String
}

private func field<T>(_ value: ContactsFields, _ key: String) throws -> T {
    guard let result = value[key] as? T else { throw ContactsError(message: "missing \(key)") }
    return result
}

private func number(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func bytes(_ value: Any?) -> Data {
    Data((value as? [NSNumber] ?? []).map(\.uint8Value))
}

private func orNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func userId(_ raw: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(raw))
}

private func contactData(_ value: [Any]) -> ImportableDeviceContactData {
    ImportableDeviceContactData(firstName: value[0] as? String ?? "", lastName: value[1] as? String ?? "", localIdentifiers: value.count > 2 ? value[2] as? [String] ?? [] : [])
}

private final class ContactsContext {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    let contacts = Promise<[DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData]>()
    var manager: ContactSyncManager?
    var subscription: Disposable?
    let updates = Atomic<Int>(value: 0)

    init(host: OfflineAccountCase, account: Account, engine: ScriptedEngine) {
        self.host = host
        self.account = account
        self.engine = engine
    }

    func close() {
        subscription?.dispose()
        manager = nil
        _ = try? host.first(account.postbox.transaction { _ in true })
    }

    func wait(_ label: String, _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        while try !condition() {
            guard Date() < deadline else { throw ContactsError(message: "timed out waiting for \(label)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func stored() throws -> ContactsFields {
        try host.first(account.postbox.transaction { transaction -> ContactsFields in
            var imports: [[Any]] = []
            transaction.enumerateDeviceContactImportInfoItems { key, value in
                if let identifier = TelegramDeviceContactImportIdentifier(key: key), case let .phoneNumber(phone) = identifier, let value = value as? TelegramDeviceContactImportedData {
                    switch value {
                    case let .imported(data, count, peerId):
                        imports.append([phone.rawValue, data.firstName, data.lastName, data.localIdentifiers, count, orNull(peerId.map { $0.id._internalGetInt64Value() })])
                    case .retryLater:
                        imports.append([phone.rawValue])
                    }
                }
                return true
            }
            imports.sort { ($0[0] as? String ?? "") < ($1[0] as? String ?? "") }
            let ids = transaction.getContactPeerIds().map { $0.id._internalGetInt64Value() }.sorted()
            let presences = ids.map { id -> [Any] in
                guard let presence = transaction.getPeerPresence(peerId: userId(id)) as? TelegramUserPresence else { return [id, NSNull()] }
                switch presence.status {
                case .none: return [id, "none"]
                case let .present(until): return [id, until]
                default: return [id, "approximate"]
                }
            }
            let unstored = ids.filter { transaction.getPeer(userId($0)) == nil }
            return ["imports": imports, "contacts": ids, "presences": presences, "savedCount": transaction.getRemoteContactCount(), "unstored": unstored]
        })
    }

    func step(_ step: ContactsFields) throws -> Any {
        switch try field(step, "op") as String {
        case "authorize":
            let peerId = account.peerId
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                return true
            })
        case "seed":
            let users: [[Any]] = step["users"] as? [[Any]] ?? []
            let contactIds = (step["contacts"] as? [Any] ?? []).compactMap(number)
            let imports = step["imports"] as? [[Any]] ?? []
            let savedCount = number(step["savedCount"])
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                let peers = users.map { value -> Peer in
                    TelegramUser(id: userId(number(value[0]) ?? 0), accessHash: .personal(1), firstName: value[2] as? String, lastName: value[3] as? String, username: nil, phone: value[1] as? String, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                }
                updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                if !contactIds.isEmpty {
                    transaction.replaceContactPeerIds(Set(contactIds.map(userId)))
                }
                for value in imports {
                    let identifier = TelegramDeviceContactImportIdentifier.phoneNumber(DeviceContactNormalizedPhoneNumber(rawValue: value[0] as? String ?? ""))
                    let data: TelegramDeviceContactImportedData = value.count == 1 ? .retryLater : .imported(data: contactData(Array(value.dropFirst())), importedByCount: 3, peerId: nil)
                    transaction.setDeviceContactImportInfo(identifier.key, value: data)
                }
                if let savedCount {
                    transaction.replaceRemoteContactCount(Int32(savedCount))
                }
                return true
            })
        case "reply":
            let replies = (step["replies"] as? [Any] ?? []).map { value -> ScriptedEngine.Reply in
                if let text = value as? String { return .error(text) }
                return .value(bytes(value))
            }
            engine.enqueue(try field(step, "method"), replies)
        case "start":
            let manager = ContactSyncManager(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager)
            let updates = self.updates
            subscription = manager.importRecordsUpdated.signal().start(next: { _ = updates.modify { $0 + 1 } })
            self.manager = manager
            manager.beginSync(importableContacts: contacts.get())
        case "device":
            let values: [[Any]] = try field(step, "contacts")
            var result: [DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData] = [:]
            for value in values {
                result[DeviceContactNormalizedPhoneNumber(rawValue: value[0] as? String ?? "")] = contactData(Array(value.dropFirst()))
            }
            contacts.set(.single(result))
        case "reset":
            account.stateManager.reset()
        case "requests":
            let method: String = try field(step, "method")
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(method) requests") { engine.payloads(method).count >= count }
            return engine.payloads(method).map { [UInt8]($0) }
        case "requestCount":
            return engine.payloads(try field(step, "method")).count
        case "synced":
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(count) syncs, got \(updates.with { $0 })") { updates.with { $0 } >= count }
            return updates.with { $0 }
        case "quiet":
            Thread.sleep(forTimeInterval: 0.3)
            return updates.with { $0 }
        case "stored":
            return try stored()
        case "awaitStored":
            let expected: [String: Any] = try field(step, "expected")
            let wanted = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])
            var latest = ContactsFields()
            _ = try? wait("stored contacts") {
                latest = try stored()
                return try JSONSerialization.data(withJSONObject: latest, options: [.sortedKeys]) == wanted
            }
            return latest
        default:
            throw ContactsError(message: "op")
        }
        return NSNull()
    }
}

func observeLinkedAcctContacts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, engine in
        let context = ContactsContext(host: host, account: account, engine: engine)
        defer { context.close() }
        let steps: [ContactsFields] = try field(input, "steps")
        output = try steps.enumerated().map { index, step -> Any in
            do {
                return try context.step(step)
            } catch {
                throw ContactsError(message: "step \(index): \(error)")
            }
        }
    }
    return output
}
#endif
