#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias AccountFields = [String: Any]

private struct AccountError: Error {
    let message: String
}

private func field<T>(_ value: AccountFields, _ key: String) throws -> T {
    guard let result = value[key] as? T else { throw AccountError(message: "missing \(key)") }
    return result
}

private func number(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func bytes(_ value: Any?) -> Data {
    Data((value as? [NSNumber] ?? []).map(\.uint8Value))
}

private final class Representation: CachedMediaResourceRepresentation {
    let uniqueId = "fixture"
    let keepDuration: CachedMediaRepresentationKeepDuration = .general

    func isEqual(to: CachedMediaResourceRepresentation) -> Bool {
        to.uniqueId == uniqueId
    }
}

private final class AccountContext {
    let host: OfflineAccountCase
    let harness: Account
    let engine: ScriptedEngine
    let network: Network
    let manager: AccountManager<TelegramAccountManagerTypes>
    var account: Account?
    var disposables: [String: Disposable] = [:]
    var fetchResource: ((MediaResource) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>?)?

    init(host: OfflineAccountCase, harness: Account, engine: ScriptedEngine, supplementary: Bool) {
        self.host = host
        self.harness = harness
        self.engine = engine
        network = Network.makeForTesting(engine: engine, basePath: harness.basePath, encryptionProvider: SessionContractEncryptionProvider())
        manager = AccountManager<TelegramAccountManagerTypes>(basePath: harness.basePath + "/account-module", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, resource, _, _ in
            (resource as? LocalFileMediaResource)?.fileId == 1 ? .single(.resourceSizeUpdated(7)) : nil
        }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        account = Account(accountManager: manager, id: AccountRecordId(rawValue: 9), basePath: harness.basePath, testingEnvironment: true, postbox: harness.postbox, network: network, networkArguments: harness.networkArguments, peerId: harness.peerId, auxiliaryMethods: auxiliary, supplementary: supplementary, isSupportUser: false)
    }

    func close() {
        for disposable in disposables.values { disposable.dispose() }
        disposables = [:]
        account?.shouldBeServiceTaskMaster.set(.single(.never))
        account = nil
        host.drainManager(manager)
        _ = try? host.first(harness.postbox.transaction { _ in true })
    }

    func wait(_ label: String, _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        while try !condition() {
            guard Date() < deadline else { throw AccountError(message: "timed out waiting for \(label)") }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func current() throws -> Account {
        guard let account else { throw AccountError(message: "released") }
        return account
    }

    func activity(_ value: PeerInputActivity) -> String {
        if case .typingText = value { return "typingText" }
        return "other"
    }

    func state(_ value: AccountNetworkState) -> Any {
        func proxy(_ value: AccountNetworkProxyState?) -> Any {
            value.map { [$0.address, $0.hasConnectionIssues] as [Any] } as Any? ?? NSNull()
        }
        switch value {
        case .waitingForNetwork: return ["waiting"]
        case let .connecting(value): return ["connecting", proxy(value)]
        case let .updating(value): return ["updating", proxy(value)]
        case let .online(value): return ["online", proxy(value)]
        }
    }

    func fetch(_ signal: Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>, expect: Bool) throws -> Any {
        let result = Atomic<Any?>(value: nil)
        let subscription = signal.start(next: { value in
            let described: [Any]
            switch value {
            case let .resourceSizeUpdated(size): described = ["size", size]
            case .dataPart: described = ["dataPart"]
            case .progressUpdated: described = ["progress"]
            case .replaceHeader: described = ["replaceHeader"]
            case .moveLocalFile: described = ["moveLocalFile"]
            case .moveTempFile: described = ["moveTempFile"]
            case .copyLocalItem: described = ["copyLocalItem"]
            case .reset: described = ["reset"]
            }
            _ = result.swap(described)
        }, completed: {})
        defer { subscription.dispose() }
        if expect {
            try wait("resource value") { result.with { $0 } != nil }
        } else {
            Thread.sleep(forTimeInterval: 0.3)
        }
        return result.with { $0 } ?? "silent"
    }

    func step(_ step: AccountFields) throws -> Any {
        switch try field(step, "op") as String {
        case "connection":
            let account = try current()
            let values: [[Any]] = try field(step, "values")
            let log = Atomic<[Any]>(value: [])
            let subscription = account.networkState.start(next: { value in
                _ = log.modify { $0 + [self.state(value)] }
            })
            defer { subscription.dispose() }
            try wait("initial state") { log.with { !$0.isEmpty } }
            let reached: [Any] = try field(step, "reached")
            for (value, total) in zip(values, reached) {
                let kind = value[0] as? String
                let address = value.count > 1 ? value[1] as? String : nil
                let issues = value.count > 2 ? (value[2] as? Bool ?? false) : false
                let status: ConnectionStatus
                switch kind {
                case "waiting": status = .waitingForNetwork
                case "connecting": status = .connecting(proxyAddress: address, proxyHasConnectionIssues: issues)
                case "updating": status = .updating(proxyAddress: address)
                default: status = .online(proxyAddress: address)
                }
                network.mockConnectionStatus = status
                let expected = Int(try XCTUnwrap(number(total)))
                try wait("\(expected) network states") { log.with { $0.count } >= expected }
            }
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(count) network states") { log.with { $0.count } >= count }
            Thread.sleep(forTimeInterval: 0.2)
            return log.with { $0 }
        case "loggedOut":
            let account = try current()
            let before = try host.first(account.loggedOut)
            network.loggedOut?()
            network.didReceiveSoftAuthResetError?()
            try wait("logged out") { try host.first(account.loggedOut) }
            return [before, try host.first(account.loggedOut)]
        case "master":
            let account = try current()
            let value: String = try field(step, "value")
            account.shouldBeServiceTaskMaster.set(.single(value == "now" ? .now : (value == "always" ? .always : .never)))
            let expected = value != "never"
            try wait("keep connection") { try host.first(network.shouldKeepConnection.get()) == expected }
            return try host.first(network.shouldKeepConnection.get())
        case "seed":
            let user = try XCTUnwrap(number(step["user"]))
            try host.seedUsers([user], in: harness)
            _ = try host.first(harness.postbox.transaction { transaction -> Bool in
                transaction.updatePeerPresencesInternal(presences: [PeerId(user): TelegramUserPresence(status: .present(until: Int32.max - 1), lastActivity: 0)], merge: { _, updated in updated })
                return true
            })
        case "authorize":
            let peer = harness.peerId
            _ = try host.first(harness.postbox.transaction { transaction -> Bool in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peer, state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                return true
            })
        case "foreground":
            let state = try current().applicationInForeground
            if let value = step["value"] as? Bool {
                state.set(.single(value))
            }
            return [try host.first(state.get()), try host.first(state.reported) as Any? ?? NSNull()]
        case "caughtUp":
            let manager = try current().stateManager!
            try wait("caught up") { try host.first(manager.isUpdating) == false }
        case "reply":
            engine.enqueue(try field(step, "method"), [.value(bytes(step["bytes"]))])
        case "typing":
            let account = try current()
            let peer = PeerActivitySpace(peerId: PeerId(try XCTUnwrap(number(step["user"]))), category: .global)
            switch try field(step, "action") as String {
            case "add": account.updateLocalInputActivity(peerId: peer, activity: .typingText, isPresent: true)
            case "remove": account.updateLocalInputActivity(peerId: peer, activity: .typingText, isPresent: false)
            case "acquire": disposables["typing"] = account.acquireLocalInputActivity(peerId: peer, activity: .typingText)
            default: disposables.removeValue(forKey: "typing")?.dispose()
            }
        case "requests":
            let method: String = try field(step, "method")
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(method)") { engine.payloads(method).count >= count }
            return engine.payloads(method).prefix(count).map { [UInt8]($0) }
        case "requested":
            let methods: [String] = try field(step, "methods")
            try wait("\(methods)") { methods.allSatisfy { !engine.payloads($0).isEmpty } }
            return true
        case "feed":
            let account = try current()
            TelegramEngine(account: account).feed.resumeEventReporting()
            return account.feedEventReporter === account.feedEventReporter
        case "importantTasks":
            let tasks = try host.first(try current().importantTasksRunning)
            return [Int(tasks.taskTypes.rawValue), Int(tasks.pendingMessageCount), Int(tasks.pendingStoryCount)]
        case "networkType":
            let account = try current()
            let value: String = try field(step, "value")
            func name(_ type: NetworkType) -> String {
                if case .none = type { return "none" }
                return type == .wifi ? "wifi" : "cellular"
            }
            try wait("network type \(value)") {
                try name(host.first(account.networkType)) == value && name(account.immediateNetworkType) == value
            }
            return [name(try host.first(account.networkType)), name(account.immediateNetworkType)]
        case "online":
            let account = try current()
            let forwarded: Bool = try field(step, "forwarded")
            account.shouldKeepOnlinePresence.set(.single(try field(step, "value")))
            _ = try host.first(account.shouldKeepOnlinePresence.get())
            try wait("forwarded presence") { try host.first(network.isUserOnline.get()) == forwarded }
            return try host.first(network.isUserOnline.get())
        case "addData":
            try current().addUpdates(serializedData: bytes(step["bytes"]))
        case "proxy":
            let servers = (step["servers"] as? [[Any]] ?? []).map { value in
                ProxyServerSettings(host: value[0] as? String ?? "", port: Int32(number(value[1]) ?? 0), connection: .socks5(username: value[2] as? String, password: value[3] as? String))
            }
            _ = try host.first(manager.transaction { transaction -> Bool in
                transaction.updateSharedData(SharedDataKeys.proxySettings, { _ in
                    PreferencesEntry(ProxySettings(enabled: !servers.isEmpty, servers: servers, activeServer: servers.first, useForCalls: false))
                })
                return true
            })
        case "appliedProxy":
            let expected: Bool = try field(step, "set")
            try wait("proxy") { (network.context.apiEnvironment.socksProxySettings != nil) == expected }
            guard let proxy = network.context.apiEnvironment.socksProxySettings else { return NSNull() }
            return [proxy.ip as Any, Int(proxy.port), proxy.username as Any, proxy.password as Any]
        case "requestCount":
            let method: String = try field(step, "method")
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("\(method)") { engine.payloads(method).count >= count }
            Thread.sleep(forTimeInterval: 0.1)
            return engine.payloads(method).count
        case "updates":
            let parsed = try XCTUnwrap(Api.parse(TelegramApi.Buffer(data: bytes(step["bytes"]))) as? Api.Updates)
            try current().stateManager.addUpdates(parsed)
        case "activities":
            let account = try current()
            let peer = PeerActivitySpace(peerId: PeerId(try XCTUnwrap(number(step["user"]))), category: .global)
            let count = Int(try XCTUnwrap(number(step["count"])))
            try wait("activities") { try host.first(account.peerInputActivities(peerId: peer)).count == count }
            let single = try host.first(account.peerInputActivities(peerId: peer)).map { [$0.0.toInt64(), activity($0.1)] as [Any] }
            let all = try host.first(account.allPeerInputActivities()).map { key, value in
                [key.peerId.toInt64(), value.map { [$0.0.toInt64(), activity($0.1)] as [Any] }] as [Any]
            }
            return ["peer": single, "all": all] as AccountFields
        case "reset":
            try current().resetStateManagement()
        case "resetCached":
            try current().resetCachedData()
        case "cleanup":
            return try host.terminal(current().cleanupTasks(lowImpact: try field(step, "lowImpact")))
        case "preload":
            try current().addAdditionalPreloadHistoryPeerId(peerId: PeerId(try XCTUnwrap(number(step["user"])))).dispose()
        case "usage":
            let account = try current()
            if let delta = step["delta"] as? [NSNumber] {
                updateAccountNetworkUsageStats(account: account, category: .image, delta: NetworkUsageStatsConnectionsEntry(cellular: NetworkUsageStatsDirectionsEntry(incoming: delta[0].int64Value, outgoing: delta[1].int64Value), wifi: NetworkUsageStatsDirectionsEntry(incoming: delta[2].int64Value, outgoing: delta[3].int64Value)))
            }
            let stats = try host.first(accountNetworkUsageStats(account: account, reset: []))
            return [stats.image, stats.generic, stats.video].map { [$0.cellular.incoming, $0.cellular.outgoing, $0.wifi.incoming, $0.wifi.outgoing] }
        case "setup":
            let account = try current()
            if step["handlers"] as? Bool == true {
                setupAccount(account, fetchCachedResourceRepresentation: { account, _, representation in
                    .single(.temporaryPath("\(representation.uniqueId)-\(account.id.int64)"))
                }, transformOutgoingMessageMedia: { _, _, media, _ in .single(media) })
            } else {
                setupAccount(account)
            }
            return [account.transformOutgoingMessageMedia != nil, account.pendingMessageManager.transformOutgoingMessageMedia != nil, account.pendingUpdateMessageManager.transformOutgoingMessageMedia != nil]
        case "resource":
            let fetch = try XCTUnwrap(harness.postbox.mediaBox.fetchResource)
            let resource: MediaResource
            switch try field(step, "kind") as String {
            case "custom": resource = LocalFileMediaResource(fileId: 1)
            case "unknown": resource = LocalFileMediaResource(fileId: 2)
            default: resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 5, accessHash: 6, size: 100, fileReference: Data([1]), fileName: nil)
            }
            return try self.fetch(fetch(resource, .single([(0 ..< 100, .default)]), nil), expect: try field(step, "expect"))
        case "representation":
            let fetch = try XCTUnwrap(harness.postbox.mediaBox.fetchCachedResourceRepresentation)
            let result = Atomic<String?>(value: nil)
            let subscription = fetch(LocalFileMediaResource(fileId: 1), Representation()).start(next: { value in
                if case let .temporaryPath(path) = value {
                    _ = result.swap(path)
                }
            })
            defer { subscription.dispose() }
            if try field(step, "expect") {
                try wait("representation") { result.with { $0 } != nil }
            } else {
                Thread.sleep(forTimeInterval: 0.3)
            }
            return result.with { $0 } ?? "silent"
        case "release":
            account?.shouldBeServiceTaskMaster.set(.single(.never))
            weak var released = account
            account = nil
            try wait("account release") { released == nil }
        case "liveIds":
            let records: [[Any]] = try field(step, "records")
            let parsed = records.map { record -> AccountRecord<TelegramAccountRecordAttribute> in
                let attributes: [TelegramAccountRecordAttribute] = record[1] as? Bool == true ? [.sortOrder(AccountSortOrderAttribute(order: 1)), .loggedOut(LoggedOutAccountAttribute())] : [.sortOrder(AccountSortOrderAttribute(order: 1))]
                return AccountRecord(id: AccountRecordId(rawValue: number(record[0]) ?? 0), attributes: attributes, temporarySessionId: nil)
            }
            return networkEngineLiveAccountIds(records: parsed).sorted()
        default:
            throw AccountError(message: "op")
        }
        return NSNull()
    }
}

func observeLinkedAcctAccount(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { harness, engine in
        let context = AccountContext(host: host, harness: harness, engine: engine, supplementary: input["supplementary"] as? Bool ?? true)
        defer { context.close() }
        let steps: [AccountFields] = try field(input, "steps")
        output = try steps.enumerated().map { index, step -> Any in
            do {
                return try context.step(step)
            } catch {
                throw AccountError(message: "step \(index): \(error)")
            }
        }
    }
    return output
}
#endif
