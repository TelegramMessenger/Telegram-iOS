#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias LeanFields = [String: Any]

private struct LeanError: Error {
    let message: String
}

private func leanField<T>(_ value: LeanFields, _ key: String) throws -> T {
    guard let result = value[key] as? T else { throw LeanError(message: "missing \(key)") }
    return result
}

private func leanNumber(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func leanBytes(_ value: Any?) -> Data {
    Data((value as? [NSNumber] ?? []).map(\.uint8Value))
}

private func leanOrNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func leanPeer(_ id: PeerId) -> [Any] {
    [Int(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func leanChannelPeerId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id))
}

private final class LeanContext {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    var manager: AccountStateManager
    var accountsManager: AccountManager<TelegramAccountManagerTypes>?
    let events = Atomic<[Any]>(value: [])
    let results = Atomic<[String: [Any]]>(value: [:])
    var subscriptions: [String: Disposable] = [:]
    var holds: [String: DispatchGroup] = [:]
    let accountsDirectory: URL

    init(host: OfflineAccountCase, account: Account, engine: ScriptedEngine) {
        self.host = host
        self.account = account
        self.engine = engine
        self.manager = account.stateManager
        let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        self.accountsDirectory = tempRoot.appendingPathComponent("linked-acct-lean-\(UUID().uuidString)")
    }

    func close() {
        for group in holds.values { group.leave() }
        holds = [:]
        for subscription in subscriptions.values { subscription.dispose() }
        subscriptions = [:]
        if let accountsManager {
            host.drainManager(accountsManager)
            self.accountsManager = nil
        }
        _ = try? host.first(account.postbox.transaction { _ in true })
        try? FileManager.default.removeItem(at: accountsDirectory)
    }

    func wait(_ label: String, _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        while try !condition() {
            guard Date() < deadline else { throw LeanError(message: "timed out waiting for \(label)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func record<T>(_ name: String, _ signal: Signal<T, NoError>, _ describe: @escaping (T) -> Any) {
        let results = self.results
        _ = results.modify { current in
            var current = current
            current[name] = []
            return current
        }
        subscriptions[name] = signal.start(next: { value in
            let described = describe(value)
            _ = results.modify { current in
                var current = current
                current[name, default: []].append(described)
                return current
            }
        }, completed: {
            _ = results.modify { current in
                var current = current
                current[name, default: []].append("completed")
                return current
            }
        })
    }

    func drainManager() throws {
        _ = try host.first(manager.priorityProbe())
    }

    func step(_ step: LeanFields) throws -> Any {
        switch try leanField(step, "op") as String {
        case "seed":
            let users = (step["users"] as? [Any] ?? []).compactMap(leanNumber)
            try host.seedUsers(users, in: account)
            let channels = (step["channels"] as? [Any] ?? []).compactMap(leanNumber).map { id -> Peer in
                TelegramChannel(id: leanChannelPeerId(id), accessHash: .personal(id + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            }
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                updatePeersCustom(transaction: transaction, peers: channels, update: { _, updated in updated })
                return true
            })
        case "authorize":
            let peerId = account.peerId
            let pts = Int32(leanNumber(step["pts"]) ?? 1)
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                let inner = step["noState"] as? Bool == true ? nil : AuthorizedAccountState.State(pts: pts, qts: 0, date: 1, seq: 0)
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: inner, invalidatedChannels: []))
                return true
            })
        case "channelState":
            let peerId = leanChannelPeerId(try XCTUnwrap(leanNumber(step["peer"])))
            let pts = leanNumber(step["pts"])
            return try host.first(account.postbox.transaction { transaction -> Any in
                if let pts {
                    transaction.setPeerChatState(peerId, state: ChannelState(pts: Int32(pts), invalidatedPts: nil, synchronizedUntilMessageId: nil))
                    return NSNull()
                }
                return leanOrNull((transaction.getPeerChatState(peerId) as? ChannelState)?.pts)
            })
        case "leanManager":
            let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: accountsDirectory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
            self.accountsManager = accounts
            let variant: LeanSyncCoreVariant = step["oneMachine"] as? Bool == true ? .oneMachine : .core
            manager = AccountStateManager(accountPeerId: account.peerId, accountManager: accounts, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(true), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: variant)
        case "connected":
            account.network.mockConnectionStatus = .online(proxyAddress: nil)
        case "reply":
            let replies = (step["replies"] as? [Any] ?? []).map { value -> ScriptedEngine.Reply in
                if let text = value as? String { return .error(text) }
                return .value(leanBytes(value))
            }
            engine.enqueue(try leanField(step, "method"), replies)
        case "hold":
            let name: String = try leanField(step, "name")
            let group = DispatchGroup()
            group.enter()
            holds[name] = group
            engine.enqueue(try leanField(step, "method"), [.after(group, delay: .milliseconds(0), leanBytes(step["reply"]))])
        case "release":
            holds.removeValue(forKey: try leanField(step, "name"))?.leave()
        case "watch":
            for name in try leanField(step, "signals") as [String] {
                switch name {
                case "significant":
                    subscriptions[name] = manager.significantStateUpdateCompleted.start(next: { [weak self] _ in
                        _ = self?.events.modify { $0 + [["significant"]] }
                    })
                case "channelPolls":
                    subscriptions[name] = manager.channelPolls(peerId: leanChannelPeerId(5)).start(next: { [weak self] value in
                        _ = self?.events.modify { $0 + [["channelPolls", value]] }
                    })
                default:
                    throw LeanError(message: "signal \(name)")
                }
            }
            try drainManager()
        case "reset":
            manager.reset()
        case "events":
            let count = Int(try XCTUnwrap(leanNumber(step["count"])))
            try wait("\(count) events") { events.with { $0.count } >= count }
            Thread.sleep(forTimeInterval: 0.2)
            try drainManager()
            return events.swap([])
        case "requests":
            let method: String = try leanField(step, "method")
            let count = Int(try XCTUnwrap(leanNumber(step["count"])))
            try wait("\(method) requests") { engine.payloads(method).count >= count }
            return engine.payloads(method).map { [UInt8]($0) }
        case "requestCount":
            try drainManager()
            return engine.payloads(try leanField(step, "method")).count
        case "state":
            return try host.first(account.postbox.transaction { transaction -> [Any] in
                guard let state = (transaction.getState() as? AuthorizedAccountState)?.state else { return [] }
                return [state.pts, state.qts, state.date, state.seq]
            })
        case "pollOnce":
            let signal = pollChannelOnce(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: leanChannelPeerId(try XCTUnwrap(leanNumber(step["peer"]))), stateManager: manager, delayCompletion: false)
            record(try leanField(step, "name"), signal) { $0 }
        case "channelPoll":
            record(try leanField(step, "name"), manager.standalonePollChannel(peerId: leanChannelPeerId(try XCTUnwrap(leanNumber(step["peer"]))))) { _ in NSNull() }
        case "standalonePoll":
            record(try leanField(step, "name"), manager.standalonePollDifference()) { $0 }
        case "results":
            let name: String = try leanField(step, "name")
            let count = Int(try XCTUnwrap(leanNumber(step["count"])))
            try wait("\(count) results of \(name)") { (results.with { $0[name] }?.count ?? 0) >= count }
            Thread.sleep(forTimeInterval: 0.1)
            return results.with { $0[name] ?? [] }
        case "dispose":
            subscriptions.removeValue(forKey: try leanField(step, "name"))?.dispose()
            try drainManager()
        case "incomingCall":
            let data = leanBytes(step["bytes"])
            let extracted = AccountStateManager.extractIncomingCallUpdate(data: data).map { value -> [Any] in
                [value.callId, value.callAccessHash, value.timestamp, leanPeer(value.peer.id), value.isVideo, value.isConference]
            }
            let done = Atomic<[Any]>(value: [])
            manager.processIncomingCallUpdate(data: data, completion: { result in
                _ = done.modify { $0 + [leanOrNull(result.map { [leanPeer($0.0.peerId), $0.0.isVideo] as [Any] })] }
            })
            try wait("call completion") { done.with { !$0.isEmpty } }
            Thread.sleep(forTimeInterval: 0.05)
            return [leanOrNull(extracted), done.with { $0 }] as [Any]
        default:
            throw LeanError(message: "op")
        }
        return NSNull()
    }
}

func observeLinkedAcctLean(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, engine in
        let context = LeanContext(host: host, account: account, engine: engine)
        defer { context.close() }
        let steps: [LeanFields] = try leanField(input, "steps")
        output = try steps.enumerated().map { index, step -> Any in
            do {
                return try context.step(step)
            } catch {
                throw LeanError(message: "step \(index): \(error)")
            }
        }
    }
    return output
}
#endif
