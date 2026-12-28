#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias ArchiveFields = [String: Any]

private func archiveMessageId(_ row: [Int64]) -> MessageId {
    MessageId(peerId: PeerId(row[0]), namespace: Namespaces.Message.Cloud, id: Int32(row[1]))
}

private func archiveOpen(_ path: String, host: OfflineAccountCase) throws -> Postbox {
    let encryption = ValueBoxEncryptionParameters(
        forceEncryptionIfNoSet: false,
        key: try XCTUnwrap(.init(data: Data(count: 32))),
        salt: try XCTUnwrap(.init(data: Data(count: 16)))
    )
    return try host.first(openPostbox(basePath: path, seedConfiguration: telegramPostboxSeedConfiguration,
        encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200,
        isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
}

private func archiveDrain(_ postbox: Postbox, host: OfflineAccountCase) {
    _ = try? host.first(postbox.mediaBox.storageBox.all())
    _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
    postbox.mediaBox.dataQueue.sync {}
}

private func archivePhase(_ phase: LeftOutArchive) -> String {
    switch phase {
    case .no: return "no"
    case .waiting: return "waiting"
    case .answers: return "answers"
    }
}

private func archiveSnapshot(_ postbox: Postbox, messages: [[Int64]], host: OfflineAccountCase) throws -> ArchiveFields {
    try host.first(postbox.transaction { transaction -> ArchiveFields in
        let state = (transaction.getState() as? AuthorizedAccountState)?.state
        let groups: [PeerGroupId] = [.root, Namespaces.PeerGroup.archive]
        return [
            "key": PreferencesKeys.leftOutArchive.getInt32(0),
            "note": transaction.getPreferencesEntry(key: PreferencesKeys.leftOutArchive) != nil,
            "state": state.map { [$0.pts, $0.qts, $0.date, $0.seq] as Any } ?? NSNull(),
            "holes": groups.map { group in
                transaction.allChatListHoles(groupId: group).map { hole in
                    [hole.index.id.peerId.toInt64(), Int64(hole.index.id.id), Int64(hole.index.timestamp)]
                }
            },
            "chats": groups.map { transaction.chatListGetAllPeerIds(groupId: $0).map { $0.toInt64() }.sorted() },
            "messages": messages.map { transaction.getMessage(archiveMessageId($0))?.text as Any? ?? NSNull() }
        ]
    })
}

func observeLinkedArchiveRecovery(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    let temporary = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.temporaryDirectory
    let directory = temporary.appendingPathComponent("archive-contract-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let start = ProcessInfo.processInfo.systemUptime
    let requests = Atomic<[[Any]]>(value: [])
    let methods = try XCTUnwrap(input["methods"] as? [String])
    let engine = ScriptedEngine(observeRequest: { request in
        guard let method = request.shortMetadata.functionName, methods.contains(method) else { return }
        let context = NetworkEngineErrorContext(floodWaitSeconds: 0, floodWaitErrorText: nil, internalServerErrorCount: 1)
        let row: [Any] = [method, Array(request.payload), request.shouldContinueAfterError(context), ProcessInfo.processInfo.systemUptime - start]
        _ = requests.modify { $0 + [row] }
    })
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: SessionContractEncryptionProvider())
    let peer = host.fixtureUser(1000)
    let path = directory.appendingPathComponent("postbox").path
    var postbox: Postbox? = try archiveOpen(path, host: host)
    var accounts: AccountManager<TelegramAccountManagerTypes>?
    var manager: AccountStateManager?
    let managed = MetaDisposable()
    let probe = MetaDisposable()
    let updating = MetaDisposable()
    let phases = Atomic<[String]>(value: [])
    let updates = Atomic<[Bool]>(value: [])
    var holds: [String: DispatchGroup] = [:]
    defer {
        managed.dispose()
        probe.dispose()
        updating.dispose()
        holds.values.forEach { $0.leave() }
        manager = nil
        if let accounts { host.drainManager(accounts) }
        if let postbox { archiveDrain(postbox, host: host) }
        accounts = nil
        postbox = nil
        Postbox.sharedQueue.sync {}
    }

    var output: [Any] = []
    for step in try XCTUnwrap(input["steps"] as? [ArchiveFields]) {
        let operation = step["op"] as! String
        if operation == "reopen" {
            archiveDrain(try XCTUnwrap(postbox), host: host)
            weak var previous = postbox
            postbox = nil
            let deadline = ProcessInfo.processInfo.systemUptime + 3.0
            while previous != nil && ProcessInfo.processInfo.systemUptime < deadline {
                Postbox.sharedQueue.sync {}
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            output.append(previous == nil)
            Postbox.sharedQueue.sync {}
            postbox = try archiveOpen(path, host: host)
            continue
        }
        let box = try XCTUnwrap(postbox)
        var observation: Any = NSNull()
        switch operation {
        case "authorize":
            let state = (step["state"] as? [Int32]).map { AuthorizedAccountState.State(pts: $0[0], qts: $0[1], date: $0[2], seq: $0[3]) }
            _ = try host.first(box.transaction { transaction in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peer.id, state: state, invalidatedChannels: []))
                updatePeersCustom(transaction: transaction, peers: [peer], update: { _, value in value })
            })
        case "reply":
            let method = step["method"] as! String
            engine.enqueue(method, (step["values"] as! [Any]).map { value in
                guard let spec = value as? ArchiveFields else {
                    return .value(Data(value as! [UInt8]))
                }
                if let code = spec["code"] as? Int32 {
                    return .rpcError(code, spec["text"] as! String)
                }
                let data = Data(spec["data"] as! [UInt8])
                if let hold = spec["hold"] as? String {
                    let group = DispatchGroup()
                    group.enter()
                    holds[hold] = group
                    return .after(group, delay: .milliseconds(0), data)
                }
                return .valueWithInfo(data, NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0,
                    transmissions: 1, answeredMessageId: spec["id"] as? Int64 ?? 0, chainedToMessageId: spec["after"] as? Int64 ?? 0))
            })
        case "release":
            holds.removeValue(forKey: step["name"] as! String)?.leave()
        case "note":
            _ = try host.first(box.transaction { noteArchivePage(transaction: $0, leftOut: step["value"] as! Bool) })
        case "filters":
            _ = try host.first(box.transaction { transaction in
                var state = ChatListFiltersState.default
                state.filters = [.allChats]
                transaction.setPreferencesEntry(key: PreferencesKeys.chatListFilters, value: PreferencesEntry(state))
            })
        case "hole":
            let group = PeerGroupId(rawValue: step["group"] as! Int32)
            _ = try host.first(box.transaction {
                if step["remove"] as? Bool == true {
                    $0.replaceChatListHole(groupId: group, index: topChatListHole.index, hole: nil)
                } else {
                    $0.addChatListHole(groupId: group, hole: topChatListHole)
                }
            })
        case "fill":
            let group = PeerGroupId(rawValue: step["group"] as! Int32)
            observation = try host.terminal(fetchChatListHole(postbox: box, network: network, accountPeerId: peer.id,
                groupId: group, hole: topChatListHole))
        case "attempt":
            let group = PeerGroupId(rawValue: step["group"] as! Int32)
            let location: FetchChatListLocation = group == .root ? .general : .group(group)
            let signal = fetchChatListAttempt(accountPeerId: peer.id, postbox: box, network: network, location: location,
                upperBound: topChatListHole.index, hash: 0, limit: chatListPageLimit(location: location, upperBound: topChatListHole.index),
                retries: false)
            |> map { page -> Any in
                page.map { ["page", $0.archiveWasLeftOut, $0.chatPeerIds.map { $0.toInt64() }] as [Any] } as Any? ?? NSNull()
            }
            |> `catch` { error -> Signal<Any, NoError> in
                .single(["error", error.errorCode, error.errorDescription ?? ""])
            }
            observation = try host.first(signal)
        case "reset":
            observation = try host.terminal(_internal_resetAccountState(postbox: box, network: network, accountPeerId: peer.id,
                pts: step["pts"] as! Int32))
        case "launch":
            let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path,
                isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
                accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
            accounts = accountManager
            let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) },
                prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
            let variant: LeanSyncCoreVariant = step["variant"] as? String == "oneMachine" ? .oneMachine : .core
            let stateManager = AccountStateManager(accountPeerId: peer.id, accountManager: accountManager, postbox: box, network: network,
                callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(true),
                peerInputActivityManager: nil, auxiliaryMethods: auxiliary, ignoresShortSentMessages: false, syncCoreVariant: variant)
            manager = stateManager
            network.mockConnectionStatus = .online(proxyAddress: nil)
            updating.set(stateManager.isUpdating.start(next: { value in _ = updates.modify { $0 + [value] } }))
            stateManager.reset()
            observation = stateManager.usesLeanSyncCore
        case "manage":
            managed.set(managedChatListHoles(network: network, postbox: box, accountPeerId: peer.id, stateManager: manager,
                leftOutArchivePause: step["pause"] as! Double).start())
        case "probe":
            probe.set(leftOutArchive(postbox: box, network: network, pause: step["pause"] as! Double,
                maxPause: step["maxPause"] as! Double).start(next: { phase in
                _ = phases.modify { $0 + [archivePhase(phase)] }
            }))
        case "stop":
            managed.set(nil)
            probe.set(nil)
        case "wait":
            let deadline = ProcessInfo.processInfo.systemUptime + (step["timeout"] as? Double ?? 5.0)
            func ready() throws -> Bool {
                if let count = step["requests"] as? Int, requests.with({ $0.count }) < count { return false }
                if let count = step["phases"] as? Int, phases.with({ $0.count }) < count { return false }
                if let updating = step["updating"] as? Bool, updates.with({ $0.last }) != updating { return false }
                if let message = step["message"] as? [Int64] {
                    return try host.first(box.transaction { $0.getMessage(archiveMessageId(message)) != nil })
                }
                return true
            }
            var reached = try ready()
            while !reached && ProcessInfo.processInfo.systemUptime < deadline {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
                reached = try ready()
            }
            observation = reached
        case "clock":
            observation = ProcessInfo.processInfo.systemUptime - start
        case "snapshot":
            var values = try archiveSnapshot(box, messages: step["messages"] as? [[Int64]] ?? [], host: host)
            values["requests"] = requests.with { $0 }
            values["phases"] = phases.with { $0 }
            values["updating"] = updates.with { $0 }
            observation = values
        default:
            throw NSError(domain: "Unknown archive operation", code: 1)
        }
        output.append(observation)
    }
    return output
}
#endif
