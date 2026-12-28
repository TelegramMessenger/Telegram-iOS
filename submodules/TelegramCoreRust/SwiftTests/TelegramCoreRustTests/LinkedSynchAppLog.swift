#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class AppLogBox {
    private let lock = NSLock()
    private var contexts: [String: AppLogEventContext] = [:]
    private var clockReads = 0
    private var events: [Any]?

    func set(_ name: String, _ context: AppLogEventContext) {
        contexts[name] = context
    }

    func context(_ name: Any) -> AppLogEventContext? {
        (name as? String).flatMap { contexts[$0] }
    }

    func identifier(_ name: Any) -> String? {
        if (name as? String) == "stale" {
            return "stale"
        }
        return context(name)?.identifier
    }

    func release() {
        contexts.removeAll()
    }

    func resetClock() {
        lock.lock()
        clockReads = 0
        events = nil
        lock.unlock()
    }

    func clock(_ first: Double, _ later: Double) -> Double {
        lock.lock()
        defer { lock.unlock() }
        clockReads += 1
        return clockReads == 1 ? first : later
    }

    func record(_ value: [Any]) {
        lock.lock()
        events = value
        lock.unlock()
    }

    var recorded: Any {
        lock.lock()
        defer { lock.unlock() }
        return events.map { $0 as Any } ?? NSNull()
    }
}

private func appLogData(_ value: Any) -> JSON {
    if let length = value as? NSNumber {
        return .dictionary(["k": .string(String(repeating: "a", count: length.intValue))])
    }
    if (value as! String) == "string" {
        return .string("x")
    }
    return .dictionary([:])
}

private func appLogAppend(_ environment: LinkedSynchEnvironment, _ contents: PostboxCoding) throws {
    try environment.transaction { $0.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: contents) }
}

private func appLogSent(_ events: [Api.InputAppEvent]) -> [Any] {
    events.map { event -> Any in
        switch event {
        case let .inputAppEvent(data):
            return [Int64(data.time), data.type, data.peer] as [Any]
        }
    }
}

private func appLogBatch(_ environment: LinkedSynchEnvironment, _ box: AppLogBox, first: Double, later: Double, timeout: Double, finishes: Bool, meanwhile: () -> Void) throws {
    let entries = try environment.entries(OperationLogTags.SynchronizeAppLogEvents)
    box.resetClock()
    let started = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let disposable = synchronizeAppLogEventsBatch(postbox: environment.postbox, entries: entries, clock: { box.clock(first, later) }, requestTimeout: timeout, send: { events in
        box.record(appLogSent(events))
        started.signal()
        return finishes ? .complete() : .never()
    }).start(completed: {
        finished.signal()
    })
    defer { disposable.dispose() }
    if !finishes {
        _ = started.wait(timeout: .now() + 25)
    }
    meanwhile()
    let completed = finished.wait(timeout: .now() + 25) == .success
    environment.trace.append(["batch", completed, box.recorded] as [Any])
}

private func appLogReady(_ environment: LinkedSynchEnvironment, _ box: AppLogBox, steps: [[Any]], batchDelay: Double) throws {
    let entries = try environment.entries(OperationLogTags.SynchronizeAppLogEvents)
    let plain = entries.filter { entry in
        if let operation = entry.contents as? SynchronizeAppLogEventsOperation, case .sync = operation.content {
            return false
        }
        return true
    }
    let sync = entries.filter { entry in
        if let operation = entry.contents as? SynchronizeAppLogEventsOperation, case .sync = operation.content {
            return true
        }
        return false
    }
    let now = Atomic<Double>(value: 0)
    let updates = Signal<[PeerMergedOperationLogEntry], NoError> { subscriber in
        for step in steps {
            _ = now.swap(Double(synchNumber(step[2])))
            var batch = Array(plain.prefix(Int(synchInt(step[0]))))
            if synchBool(step[1]) {
                batch += sync
            }
            subscriber.putNext(batch)
        }
        return EmptyDisposable
    }
    let emitted = Atomic<Int?>(value: nil)
    let semaphore = DispatchSemaphore(value: 0)
    let disposable = readyAppLogEventsBatch(updates, batchDelay: batchDelay, clock: { now.with { $0 } }).start(next: { value in
        _ = emitted.swap(value.count)
        semaphore.signal()
    })
    let immediate = emitted.with { $0 } != nil
    if !immediate {
        _ = semaphore.wait(timeout: .now() + (batchDelay < 1 ? 25 : 1.5))
    }
    disposable.dispose()
    let count = emitted.with { $0 }
    environment.trace.append(["ready", count.map { $0 as Any } ?? NSNull(), immediate] as [Any])
}

private func appLogDescribe(_ contents: PostboxCoding) -> Any {
    guard let operation = contents as? SynchronizeAppLogEventsOperation else {
        return "other"
    }
    switch operation.content {
    case .sync:
        return "sync"
    case let .add(_, type, _, _):
        return type
    }
}

func observeLinkedSynchAppLog(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let box = AppLogBox()
    defer { box.release() }
    let result = try LinkedSynchEnvironment.observe(input, host: host, configure: { environment in
        environment.tags = ["appLog": OperationLogTags.SynchronizeAppLogEvents]
        environment.describe = appLogDescribe
        environment.loops["appLog"] = { [unowned environment] core in
            managedSynchronizeAppLogEventsOperations(postbox: environment.postbox, network: environment.network, stateManager: core ? try environment.manager(core: true) : nil)
        }
    }, perform: { name, action, environment in
        switch name {
        case "context":
            box.set(action[1] as! String, makeAppLogEventContext(postbox: environment.postbox))
        case "invalidate":
            box.context(action[1])!.invalidate()
        case "event":
            _internal_addAppLogEvent(postbox: environment.postbox, time: Date().timeIntervalSince1970 + Double(synchNumber(action[2])), type: action[3] as! String, data: appLogData(action[4]), context: box.context(action[1]))
        case "transactionEvent":
            try environment.transaction { _internal_addAppLogEvent(transaction: $0, time: Date().timeIntervalSince1970, type: action[1] as! String, data: .dictionary([:])) }
        case "raw":
            let content = SynchronizeAppLogEventsOperationContent.add(time: Double(synchNumber(action[2])), type: action[3] as! String, peerId: PeerId(7), data: appLogData(action[4]))
            try appLogAppend(environment, SynchronizeAppLogEventsOperation(content: content, collectionId: box.identifier(action[1])))
        case "rawMany":
            let identifier = box.identifier(action[1])
            let count = Int(synchInt(action[2]))
            let data = appLogData(action[4])
            let time = Double(synchNumber(action[3]))
            try environment.transaction { transaction in
                for index in 0 ..< count {
                    let content = SynchronizeAppLogEventsOperationContent.add(time: time, type: "e\(index)", peerId: nil, data: data)
                    transaction.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeAppLogEventsOperation(content: content, collectionId: identifier))
                }
            }
        case "recentMany":
            let identifier = box.identifier(action[1])
            let count = Int(synchInt(action[2]))
            let data = appLogData(action[3])
            let time = Date().timeIntervalSince1970
            try environment.transaction { transaction in
                for index in 0 ..< count {
                    let content = SynchronizeAppLogEventsOperationContent.add(time: time, type: "e\(index)", peerId: nil, data: data)
                    transaction.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeAppLogEventsOperation(content: content, collectionId: identifier))
                }
            }
        case "message":
            let id = MessageId(peerId: synchPeerId(action[1]), namespace: Namespaces.Message.Cloud, id: synchInt(action[2]))
            let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "m", attributes: [], media: [])
            try environment.transaction { transaction in
                _ = transaction.addMessages([message], location: .Random)
            }
        case "autosave", "autosaveNow":
            let messageId = MessageId(peerId: synchPeerId(action[1]), namespace: Namespaces.Message.Cloud, id: synchInt(action[2]))
            let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: synchNumber(action[3]))
            if name == "autosave" {
                try environment.transaction { addSynchronizeAutosaveItemOperation(transaction: $0, messageId: messageId, mediaId: mediaId) }
            } else {
                let finished = DispatchSemaphore(value: 0)
                let disposable = addSynchronizeAutosaveItemOperation(postbox: environment.postbox, messageId: messageId, mediaId: mediaId).start(completed: {
                    finished.signal()
                })
                _ = finished.wait(timeout: .now() + 25)
                disposable.dispose()
            }
        case "autosaved":
            environment.trace.append(try environment.transaction { transaction in
                _internal_getSynchronizeAutosaveItemOperations(transaction: transaction).map { [$0.index, $0.message.id.id, $0.mediaId.id] as [Any] }
            })
        case "autosaveRemove":
            let indices = (action[1] as! [Any]).map(synchInt)
            try environment.transaction { _internal_removeSyncrhonizeAutosaveItemOperations(transaction: $0, indices: indices) }
        case "rawSync":
            try appLogAppend(environment, SynchronizeAppLogEventsOperation(content: .sync, collectionId: box.identifier(action[1])))
        case "alien":
            try appLogAppend(environment, SynchronizeConsumeMessageContentsOperation(messageIds: []))
        case "invoke":
            invokeAppLogEventsSynchronization(postbox: environment.postbox)
        case "invokeUntilRequested":
            let requested = environment.wait {
                if !environment.engine.payloads(action[1] as! String).isEmpty {
                    return true
                }
                invokeAppLogEventsSynchronization(postbox: environment.postbox)
                Thread.sleep(forTimeInterval: 0.3)
                return false
            }
            environment.trace.append(["requested", requested] as [Any])
        case "purge":
            _ = try environment.host.first(purgeInvalidAppLogEvents(postbox: environment.postbox))
        case "summary":
            environment.trace.append(try environment.transaction { transaction -> Any in
                var types: [Any] = []
                transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAppLogEvents, { entry in
                    types.append(appLogDescribe(entry.contents))
                    return true
                })
                return [types.count, types.first ?? NSNull(), types.last ?? NSNull()] as [Any]
            })
        case "batch":
            try appLogBatch(environment, box, first: Double(synchNumber(action[1])), later: Double(synchNumber(action[2])), timeout: Double(synchNumber(action[3])) / 1000.0, finishes: synchBool(action[4]), meanwhile: {})
        case "batchInvalidating":
            let context = box.context(action[1])!
            let first = Double(synchNumber(action[2]))
            try appLogBatch(environment, box, first: first, later: first, timeout: 30, finishes: false, meanwhile: { context.invalidate() })
        case "ready":
            try appLogReady(environment, box, steps: action[1] as! [[Any]], batchDelay: Double(synchNumber(action[2])) / 1000.0)
        default:
            throw CocoaError(.featureUnsupported)
        }
    })
    var output = result as! [String: Any]
    return output
}
#endif
