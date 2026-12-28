#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z1TempDir(_ prefix: String) -> URL {
    let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func z1PeerId(_ value: Any?) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(fields[0].int32Value), id: PeerId.Id._internalFromInt64Value(fields[1].int64Value))
}

private func z1Reply(_ value: [String: Any]) -> ScriptedEngine.Reply {
    if let error = value["error"] as? [Any] { return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String) }
    return .value(Data((value["ok"] as! [NSNumber]).map { $0.uint8Value }))
}

private final class Z1Probe {}

private func observeRecorderWithQts() -> Any {
    let recorder = SyncCoreRecorder(policy: SyncCorePolicy(gapWaitMillis: 50, kind: .mainApp))
    let peers = Z1Probe()
    let source = Z1Probe()
    let content = Z1Probe()
    let update = SyncCoreUpdateRecord(span: SyncCoreSpan(last: 7, count: 1), kind: .other, content: content)
    recorder.recordInput(.pushed(groups: [.withQts(updates: [update], peers: peers)], source: source))
    let replayed = recorder.replay() != nil
    let json = try! JSONSerialization.jsonObject(with: recorder.json()!)
    return [
        "handles": recorder.handleCount,
        "replayed": replayed,
        "json": json
    ] as [String: Any]
}

private func observeRefreshDefaultClosures(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] { engine.enqueue(method, replies.map(z1Reply)) }
        let env = SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false)
        let schedule = TranscriptionModelsSchedule()
        var outcomes: [String] = []
        for name in input["entries"] as! [String] {
            let entry: SyncCoreRefreshEntry = name == "appUpdate" ? .appUpdate : .contactBirthdays
            let outcome = try host.first(syncCoreRefreshPass(entry: entry, sendsHash: true, postbox: account.postbox, network: account.network, accountPeerId: account.peerId, environment: env, transcriptionModelsSchedule: schedule))
            switch outcome {
            case let .answered(nextMillis):
                outcomes.append("answered:\(nextMillis.map { "\($0)" } ?? "nil")")
            case .refused:
                outcomes.append("refused")
            case .failed:
                outcomes.append("failed")
            }
        }
        result["outcomes"] = outcomes
        result["appUpdate"] = engine.payloads("help.getAppUpdate").map { [UInt8]($0).map { Int($0) } }
        result["birthdays"] = engine.payloads("contacts.getBirthdays").map { [UInt8]($0).map { Int($0) } }
    }
    return result
}

private func observeOutboxHelpers() -> Any {
    let attempt = SyncCoreOutboxAttempt()
    let e1 = MTRpcError(errorCode: 500, errorDescription: "INTERNAL_1")!
    let e2 = MTRpcError(errorCode: 500, errorDescription: "INTERNAL_2")!
    let d1 = attempt.send(Signal<Int, MTRpcError>.fail(e1), logTag: "Test", describe: { "first" }).start()
    let d2 = attempt.send(Signal<Int, MTRpcError>.fail(e2), logTag: "Test", describe: { "second" }).start()
    var received: [String] = []
    attempt.onTransient { err in received.append("\(err.errorCode):\(err.errorDescription ?? "")") }
    d1.dispose()
    d2.dispose()

    let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42))
    let slotNoThread = SyncCoreOutboxLogSlot(tag: .drafts, peerId: peer, threadId: nil)
    let slotWithThread = SyncCoreOutboxLogSlot(tag: .drafts, peerId: peer, threadId: 99)
    let storedDefault = SyncCoreOutboxStoredEntry(slot: slotNoThread, tagLocalIndex: 3)
    let record = SyncCoreOutboxRecord(slot: slotWithThread, tagLocalIndices: [1, 2], definite: nil)

    return [
        "transient": received,
        "slotNoThread": slotNoThread.description,
        "slotWithThread": slotWithThread.description,
        "storedDefaultPull": storedDefault.pull,
        "record": record.description
    ] as [String: Any]
}

private func observeOutboxExecutorPaths(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, _ in
        let dir = z1TempDir("z1-outbox")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1Outbox")
        let peer = PeerId(0)
        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            transaction.operationLogAddEntry(peerId: peer, tag: OperationLogTags.SynchronizeSavedGifs, tagLocalIndex: .manual(1), tagMergedIndex: .automatic, contents: SynchronizeChatInputStateOperation(previousState: nil, threadId: nil))
            transaction.operationLogAddEntry(peerId: peer, tag: OperationLogTags.SynchronizeSavedGifs, tagLocalIndex: .manual(2), tagMergedIndex: .automatic, contents: SynchronizeChatInputStateOperation(previousState: nil, threadId: 20))
        })
        let indices = try host.first(account.postbox.transaction { transaction -> [Int32] in
            var ids: [Int32] = []
            transaction.operationLogEnumerateEntries(peerId: peer, tag: OperationLogTags.SynchronizeSavedGifs, { entry in
                ids.append(entry.tagLocalIndex)
                return true
            })
            return ids
        })
        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost?
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            impl = instance
            core = instance.core as? SyncCoreHost
            core?.startOthers()
        }
        defer {
            queue.sync {
                core = nil
                impl = nil
            }
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: dir)
        }

        let slot = SyncCoreOutboxLogSlot(tag: .savedGifs, peerId: peer, threadId: nil)
        let entry = SyncCoreOutboxEntry(slot: slot.lean, first: UInt64(indices.first ?? 0), last: UInt64(indices.last ?? 0))

        if let release = input["releaseBeforeDelivery"] as? Bool {
            let completed = DispatchSemaphore(value: 0)
            let trace = LinkedNetmoreLog()
            let runner = SyncCoreOutboxRunner(pick: .all, threadId: { ($0 as? SynchronizeChatInputStateOperation)?.threadId }, run: { _, picked, _, _ in
                Signal { subscriber in
                    trace.add(picked.map(\.tagLocalIndex))
                    subscriber.putCompletion()
                    completed.signal()
                    return EmptyDisposable
                }
            })
            weak var owner = impl
            weak var recipient = core
            let notifications = impl!.eventHub.notificationMessages.start(next: { trace.add(["notifications", $0.count] as [Any]) })
            let reactions = impl!.eventHub.reactionNotifications.start(next: { trace.add(["reactions", $0.count] as [Any]) })
            defer { notifications.dispose(); reactions.dispose() }
            queue.sync {
                impl!.syncCoreDispatch(core!, token: SyncCoreToken(n: 9004), events: AccountFinalStateEvents())
                impl!.syncCoreOutboxSend(core!, token: SyncCoreToken(n: 9005), entry: entry, runner: runner)
                result["answered"] = completed.wait(timeout: .now() + 10) == .success
                if release {
                    core = nil
                    impl = nil
                }
            }
            queue.sync {
                result["ownerAlive"] = owner != nil
                result["hostAlive"] = recipient != nil
                result["trace"] = trace.take()
            }
            return
        }

        queue.sync { impl!.syncCoreOutboxSend(core!, token: SyncCoreToken(n: 9001), entry: entry, runner: nil) }

        let seenIndices = Atomic<[Int32]>(value: [])
        let doneCompleteFirst = DispatchSemaphore(value: 0)
        let runnerCompleteFirst = SyncCoreOutboxRunner(
            pick: .all,
            threadId: { ($0 as? SynchronizeChatInputStateOperation)?.threadId },
            run: { _, picked, _, attempt in
                let _ = seenIndices.swap(picked.map(\.tagLocalIndex))
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                    let d = attempt.send(Signal<Void, MTRpcError>.fail(MTRpcError(errorCode: 500, errorDescription: "AFTER_COMPLETE")!), logTag: "Test", describe: { "after" }).start()
                    d.dispose()
                    doneCompleteFirst.signal()
                }
                return .complete()
            }
        )
        queue.sync { impl!.syncCoreOutboxSend(core!, token: SyncCoreToken(n: 9002), entry: entry, runner: runnerCompleteFirst) }
        let _ = doneCompleteFirst.wait(timeout: .now() + 10.0)

        let doneTransientFirst = DispatchSemaphore(value: 0)
        let runnerTransientFirst = SyncCoreOutboxRunner(
            pick: .newest,
            threadId: { ($0 as? SynchronizeChatInputStateOperation)?.threadId },
            run: { _, _, _, attempt in
                return Signal { subscriber in
                    let d = attempt.send(Signal<Void, MTRpcError>.fail(MTRpcError(errorCode: 500, errorDescription: "BEFORE_COMPLETE")!), logTag: "Test", describe: { "before" }).start()
                    d.dispose()
                    subscriber.putCompletion()
                    doneTransientFirst.signal()
                    return EmptyDisposable
                }
            }
        )
        queue.sync { impl!.syncCoreOutboxSend(core!, token: SyncCoreToken(n: 9003), entry: entry, runner: runnerTransientFirst) }
        let _ = doneTransientFirst.wait(timeout: .now() + 10.0)

        let settled = DispatchSemaphore(value: 0)
        queue.async { settled.signal() }
        let _ = settled.wait(timeout: .now() + 10.0)

        result["indices"] = indices.map { Int($0) }
        result["pickedForThread10"] = seenIndices.with { $0.map { Int($0) } }
    }
    return result
}

private func observeReadStatePaths(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        let dir = z1TempDir("z1-readstate")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1ReadState")
        let localOnlyPeer = z1PeerId(input["localOnlyPeer"])
        let indexBasedPeer = z1PeerId(input["indexBasedPeer"])
        let keepLocalPeer = z1PeerId(input["keepLocalPeer"])

        let users = [localOnlyPeer, indexBasedPeer, keepLocalPeer].map { host.fixtureUser($0.id._internalGetInt64Value()) }
        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: users, update: { _, updated in updated })
            transaction.resetIncomingReadStates([
                localOnlyPeer: [Namespaces.Message.Local: .idBased(maxIncomingReadId: 5, maxOutgoingReadId: 0, maxKnownId: 5, count: 0, markedUnread: false)],
                indexBasedPeer: [Namespaces.Message.Cloud: .indexBased(maxIncomingReadIndex: MessageIndex(id: MessageId(peerId: indexBasedPeer, namespace: Namespaces.Message.Cloud, id: 12), timestamp: 1000), maxOutgoingReadIndex: MessageIndex.lowerBound(peerId: indexBasedPeer), count: 0, markedUnread: false)],
                keepLocalPeer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 20, maxOutgoingReadId: 5, maxKnownId: 20, count: 0, markedUnread: false)]
            ])
        })

        let helperValues = try host.first(account.postbox.transaction { transaction -> [String: Any] in
            let localNone = syncCoreLocalReadState(transaction: transaction, peerId: localOnlyPeer) == nil
            let storedNil = syncCoreStoredReadState(transaction: transaction, peerId: localOnlyPeer, operation: nil) == nil
            return ["localOnlyIsNil": localNone, "storedNilOpIsNil": storedNil]
        })
        result["helpers"] = helperValues

        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost?
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            impl = instance
            core = instance.core as? SyncCoreHost
            core?.startOthers()
        }
        defer {
            queue.sync {
                core = nil
                impl = nil
            }
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: dir)
        }

        let indexSlot = SyncCoreReadStateSlot(peerId: indexBasedPeer, threadId: nil)
        queue.sync { impl!.syncCoreReadStateSend(core!, token: SyncCoreToken(n: 8001), slot: indexSlot, request: .push(mark: 1000)) }
        let serverStateForIndex: PeerReadState = .idBased(maxIncomingReadId: 15, maxOutgoingReadId: 3, maxKnownId: 15, count: 0, markedUnread: false)
        let indexPlan = SyncCoreReadStatePlan.validated(key: indexSlot.key, mark: 1000, content: SyncCoreReadStateAnswerBox(.server(state: serverStateForIndex, resetEpoch: 0)))
        queue.sync { impl!.syncCoreReadStateCommit(core!, token: SyncCoreToken(n: 8002), plan: indexPlan) }

        let keepSlot = SyncCoreReadStateSlot(peerId: keepLocalPeer, threadId: nil)
        let serverStateBehind: PeerReadState = .idBased(maxIncomingReadId: 10, maxOutgoingReadId: 8, maxKnownId: 25, count: 2, markedUnread: false)
        let keepPlan = SyncCoreReadStatePlan.validated(key: keepSlot.key, mark: 20, content: SyncCoreReadStateAnswerBox(.server(state: serverStateBehind, resetEpoch: 0)))
        queue.sync { impl!.syncCoreReadStateCommit(core!, token: SyncCoreToken(n: 8003), plan: keepPlan) }

        let waitPostbox = DispatchSemaphore(value: 0)
        queue.sync {
            var ephemeral: SyncCoreHost? = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            let nothingPlan = SyncCoreReadStatePlan.pushed(key: SyncCoreReadStateSlot(peerId: localOnlyPeer, threadId: nil).key, mark: 0, content: SyncCoreReadStateAnswerBox(.nothing))
            impl!.syncCoreReadStateCommit(ephemeral!, token: SyncCoreToken(n: 8004), plan: nothingPlan)
            let barrier = DispatchSemaphore(value: 0)
            let _ = account.postbox.transaction { _ in
                barrier.signal()
            }.start()
            let _ = barrier.wait(timeout: .now() + 10.0)
            ephemeral = nil
            waitPostbox.signal()
        }
        let _ = waitPostbox.wait(timeout: .now() + 10.0)
        let drainQueue = DispatchSemaphore(value: 0)
        queue.async { drainQueue.signal() }
        let _ = drainQueue.wait(timeout: .now() + 10.0)

        let finalStates = try host.first(account.postbox.transaction { transaction -> [String: Any] in
            var indexOut: [Int] = []
            if case let .idBased(inId, outId, known, cnt, unread)? = transaction.getPeerReadStates(indexBasedPeer)?.first(where: { $0.0 == Namespaces.Message.Cloud })?.1 {
                indexOut = [Int(inId), Int(outId), Int(known), Int(cnt), unread ? 1 : 0]
            }
            var keepOut: [Int] = []
            if case let .idBased(inId, outId, known, cnt, unread)? = transaction.getPeerReadStates(keepLocalPeer)?.first(where: { $0.0 == Namespaces.Message.Cloud })?.1 {
                keepOut = [Int(inId), Int(outId), Int(known), Int(cnt), unread ? 1 : 0]
            }
            let keepOp: String
            switch transaction.getIncomingReadStateSynchronizationOperation(keepLocalPeer) {
            case .Push?:
                keepOp = "push"
            case .Validate?:
                keepOp = "validate"
            case nil:
                keepOp = "nil"
            }
            return [
                "indexBasedAfterValidate": indexOut,
                "keepLocalAfterValidate": keepOut,
                "keepLocalOp": keepOp,
                "readHistorySent": engine.payloads("messages.readHistory").count
            ]
        })
        result["final"] = finalStates
    }
    return result
}

func observeLinkedZ1ExecMisc(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "recorderWithQts":
        return observeRecorderWithQts()
    case "refreshDefaults":
        return try observeRefreshDefaultClosures(input, host: host)
    case "outboxHelpers":
        return observeOutboxHelpers()
    case "outboxExec":
        return try observeOutboxExecutorPaths(input, host: host)
    case "readStateExec":
        return try observeReadStatePaths(input, host: host)
    default:
        fatalError()
    }
}
#endif
