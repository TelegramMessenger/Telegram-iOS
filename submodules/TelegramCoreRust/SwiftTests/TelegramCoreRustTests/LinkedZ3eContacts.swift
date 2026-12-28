#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias Z3eSyncFields = [String: Any]

private func z3eSyncData(_ value: Any?) throws -> Data {
    let numbers = try XCTUnwrap(value as? [NSNumber])
    return Data(numbers.map(\.uint8Value))
}

func observeLinkedZ3eContacts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Z3eSyncFields = [:]
    try host.withAccount { account, engine in
        var holds: [String: DispatchGroup] = [:]
        for (method, replies) in try XCTUnwrap(input["replies"] as? [String: [Any]]) {
            engine.enqueue(method, try replies.map { value -> ScriptedEngine.Reply in
                if let fields = value as? Z3eSyncFields {
                    let group = DispatchGroup()
                    group.enter()
                    holds[try XCTUnwrap(fields["hold"] as? String)] = group
                    return .after(group, delay: .milliseconds(0), try z3eSyncData(fields["value"]))
                }
                return .value(try z3eSyncData(value))
            })
        }
        let userId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(41))
        let accountPeerId = account.peerId
        try host.seedUsers([41], in: account)
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
            return true
        })
        var manager: ContactSyncManager? = ContactSyncManager(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager)
        let updates = Atomic<Int>(value: 0)
        let subscription = try XCTUnwrap(manager).importRecordsUpdated.signal().start(next: {
            _ = updates.modify { $0 + 1 }
        })
        defer {
            subscription.dispose()
            manager = nil
            holds.values.forEach { $0.leave() }
        }
        func stored() throws -> Z3eSyncFields {
            try host.first(account.postbox.transaction { transaction -> Z3eSyncFields in
                var imports: [[Any]] = []
                transaction.enumerateDeviceContactImportInfoItems { key, value in
                    if let identifier = TelegramDeviceContactImportIdentifier(key: key), case let .phoneNumber(phone) = identifier, let value = value as? TelegramDeviceContactImportedData {
                        switch value {
                        case let .imported(data, _, _):
                            imports.append([phone.rawValue, data.firstName])
                        case .retryLater:
                            imports.append([phone.rawValue])
                        }
                    }
                    return true
                }
                var presence: Any = NSNull()
                if let value = transaction.getPeerPresence(peerId: userId) as? TelegramUserPresence, case let .present(until) = value.status {
                    presence = until
                }
                return ["imports": imports, "presence": presence]
            })
        }
        func wait(_ condition: () throws -> Bool) throws {
            let deadline = Date(timeIntervalSinceNow: 30)
            while try !condition() {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
            }
        }
        func drain() throws {
            for _ in 0 ..< 5 {
                for _ in 0 ..< 2 {
                    engine.enqueue("help.getNearestDc", [.error("PROBE")])
                    _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
                }
                _ = try host.first(account.postbox.transaction { _ in true })
            }
        }
        for action in try XCTUnwrap(input["actions"] as? [Z3eSyncFields]) {
            switch try XCTUnwrap(action["op"] as? String) {
            case "start":
                var signal: Signal<[DeviceContactNormalizedPhoneNumber: ImportableDeviceContactData], NoError> = .never()
                if let phone = action["phone"] as? String {
                    signal = .single([DeviceContactNormalizedPhoneNumber(rawValue: phone): ImportableDeviceContactData(firstName: "Bob", lastName: "", localIdentifiers: [])])
                }
                manager?.beginSync(importableContacts: signal)
            case "release":
                manager = nil
            case "leave":
                try XCTUnwrap(holds.removeValue(forKey: try XCTUnwrap(action["tag"] as? String))).leave()
            case "reset":
                account.stateManager.reset()
            case "requests":
                let method = try XCTUnwrap(action["method"] as? String)
                let count = try XCTUnwrap(action["count"] as? NSNumber).intValue
                try wait { engine.payloads(method).count >= count }
            case "presence":
                try wait { !(try stored()["presence"] is NSNull) }
            case "imports":
                try wait { (try stored()["imports"] as? [[Any]])?.isEmpty == false }
            case "drain":
                try drain()
            case "settle":
                Thread.sleep(forTimeInterval: 0.3)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        try drain()
        var counts: Z3eSyncFields = [:]
        for method in try XCTUnwrap(input["methods"] as? [String]) {
            counts[method] = engine.payloads(method).count
        }
        output = ["requests": counts, "updates": updates.with { $0 }, "stored": try stored()]
    }
    return output
}
#endif
