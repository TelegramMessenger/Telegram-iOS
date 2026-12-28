#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias TaskFields = [String: Any]

private struct TaskError: Error {
    let message: String
}

private func field<T>(_ value: TaskFields, _ key: String) throws -> T {
    guard let result = value[key] as? T else { throw TaskError(message: "missing \(key)") }
    return result
}

private func orNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func bytes(_ value: Any?) -> Data {
    Data((value as? [NSNumber] ?? []).map(\.uint8Value))
}

private final class TaskContext {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    let directory: URL
    var accounts: AccountManager<TelegramAccountManagerTypes>?
    var accountId = AccountRecordId(rawValue: 0)
    var stateManager: AccountStateManager
    var tasks: AccountTaskManager?
    let polled = Atomic<[Int64]>(value: [])

    init(host: OfflineAccountCase, account: Account, engine: ScriptedEngine) {
        self.host = host
        self.account = account
        self.engine = engine
        self.stateManager = account.stateManager
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("linked-acct-tasks-\(UUID().uuidString)")
    }

    func close() {
        tasks = nil
        Account.sharedQueue.sync {}
        _ = try? host.first(account.postbox.transaction { _ in true })
        if let accounts {
            _ = try? host.first(accounts.transaction { _ in true })
        }
        accounts = nil
        try? FileManager.default.removeItem(at: directory)
    }

    func wait(_ label: String, _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        while try !condition() {
            guard Date() < deadline else { throw TaskError(message: "timed out waiting for \(label)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func create(mainApp: Bool, testing: Bool, lean: Bool) throws {
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        accounts = manager
        setTranscriptionModelsClient(version: 1, appBuild: "fixture")
        accountId = try host.first(manager.transaction { transaction -> AccountRecordId in
            let id = transaction.createRecord([])
            transaction.setCurrentId(id)
            return id
        })
        if lean {
            stateManager = AccountStateManager(accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(true), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: .core)
        }
        let polled = self.polled
        tasks = AccountTaskManager(accountId: accountId, stateManager: stateManager, accountManager: manager, appVersion: "1", polledChannel: { peerId in
            _ = polled.modify { $0 + [peerId.id._internalGetInt64Value()] }
            return .never()
        }, mediaReferenceRevalidationContext: MediaReferenceRevalidationContext(), isMainApp: mainApp, testingEnvironment: testing)
        Account.sharedQueue.sync {}
    }

    func shared() throws -> TaskFields {
        let manager = try XCTUnwrap(accounts)
        let id = accountId.int64
        func name(_ value: Int64) -> Any {
            value == id ? "self" : "other"
        }
        return try host.first(manager.sharedData(keys: [SharedDataKeys.provedHistoryIndexKillswitch, SharedDataKeys.provedHistoryWritesKillswitch, SharedDataKeys.leanSyncCoreServerKeys])
        |> take(1)
        |> map { view -> TaskFields in
            let index = view.entries[SharedDataKeys.provedHistoryIndexKillswitch]?.get(ProvedHistoryIndexKillswitch.self)
            let writes = view.entries[SharedDataKeys.provedHistoryWritesKillswitch]?.get(ProvedHistoryIndexKillswitch.self)
            let keys = view.entries[SharedDataKeys.leanSyncCoreServerKeys]?.get(LeanSyncCoreServerKeys.self)
            return [
                "index": orNull(index.map { $0.entries.map { [name($0.accountId), $0.set] as [Any] } }),
                "writes": orNull(writes.map { $0.entries.map { [name($0.accountId), $0.set] as [Any] } }),
                "keys": orNull(keys.map { $0.keys.map { [name($0.accountId), $0.enabled, orNull($0.variant)] as [Any] } })
            ]
        })
    }

    func counts(_ methods: [String]) -> [String: Int] {
        var result: [String: Int] = [:]
        for method in methods {
            result[method] = engine.payloads(method).count
        }
        return result
    }

    func step(_ step: TaskFields) throws -> Any {
        switch try field(step, "op") as String {
        case "authorize":
            let peerId = account.peerId
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                return true
            })
        case "reply":
            let replies = (step["replies"] as? [Any] ?? []).map { value -> ScriptedEngine.Reply in
                if let text = value as? String { return .error(text) }
                return .value(bytes(value))
            }
            engine.enqueue(try field(step, "method"), replies)
        case "create":
            try create(mainApp: try field(step, "mainApp"), testing: try field(step, "testing"), lean: step["lean"] as? Bool == true)
        case "reset":
            stateManager.reset()
        case "requested":
            let methods: [String] = try field(step, "methods")
            let atLeast: [String: Int] = try field(step, "atLeast")
            _ = try? wait("requests") { atLeast.allSatisfy { engine.payloads($0.key).count >= $0.value } }
            Thread.sleep(forTimeInterval: 0.3)
            return counts(methods)
        case "awaitCount":
            let method: String = try field(step, "method")
            let count: Int = try field(step, "count")
            try wait("\(method) requests") { engine.payloads(method).count >= count }
            return engine.payloads(method).count
        case "counts":
            Thread.sleep(forTimeInterval: 0.5)
            return counts(try field(step, "methods"))
        case "premium":
            stateManager.isPremiumUpdated?()
            Account.sharedQueue.sync {}
        case "reload":
            tasks?.reloadAppConfiguration()
            Account.sharedQueue.sync {}
        case "shared":
            return try shared()
        case "awaitShared":
            let expected: [String: Any] = try field(step, "expected")
            let wanted = try JSONSerialization.data(withJSONObject: expected, options: [.sortedKeys])
            var latest = TaskFields()
            _ = try? wait("shared data") {
                latest = try shared()
                return try JSONSerialization.data(withJSONObject: latest, options: [.sortedKeys]) == wanted
            }
            return latest
        case "polled":
            return polled.with { $0 }
        case "release":
            tasks = nil
            Account.sharedQueue.sync {}
        default:
            throw TaskError(message: "op")
        }
        return NSNull()
    }
}

func observeLinkedAcctTasks(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, engine in
        let context = TaskContext(host: host, account: account, engine: engine)
        defer { context.close() }
        let steps: [TaskFields] = try field(input, "steps")
        output = try steps.enumerated().map { index, step -> Any in
            do {
                return try context.step(step)
            } catch {
                throw TaskError(message: "step \(index): \(error)")
            }
        }
    }
    return output
}
#endif
