#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private struct R7FolderPhases {
    var pullQueued = false
    var foreignCleaned = false
    var foreignPresentAtFirstPull: Bool? = nil
}

private func r7fName(_ contents: PostboxCoding) -> String {
    guard let operation = contents as? SynchronizeChatListFiltersOperation else { return "foreign" }
    return operation.isPull ? "pull" : "edit"
}

private func r7fEntries(_ transaction: Transaction) -> [String] {
    var names: [String] = []
    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeChatListFilters, { entry in
        names.append(r7fName(entry.contents))
        return true
    })
    return names
}

func observeLinkedR7Folders(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let core = try XCTUnwrap(input["core"] as? Bool)
    let schedule = input["startup"] as? String ?? "immediate"
    var out: Any = NSNull()
    try host.withAccount { account, engine in
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("r7-folders-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let differenceGate = DispatchGroup()
        differenceGate.enter()
        let differenceReleased = Atomic(value: false)
        let releaseDifference = {
            if !differenceReleased.swap(true) { differenceGate.leave() }
        }
        let filterReplyGate = DispatchGroup()
        filterReplyGate.enter()
        var accountManager: AccountManager<TelegramAccountManagerTypes>?
        var stateManager: AccountStateManager?
        defer {
            stateManager = nil
            releaseDifference()
            filterReplyGate.leave()
            if let accountManager { host.drainManager(accountManager) }
        }
        if core {
            account.network.shouldKeepConnection.set(.single(true))
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
            accountManager = manager
            try host.seedUsers([1000], in: account)
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 100, qts: 5, date: 1700000000, seq: 10), invalidatedChannels: []))
                return true
            })
            let difference = Data(try XCTUnwrap(input["difference"] as? [UInt8]))
            engine.enqueue("updates.getDifference", [schedule == "immediate" ? .value(difference) : .after(differenceGate, delay: .nanoseconds(0), difference)])
            let started = AccountStateManager(accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, useLeanSyncCore: true)
            account.network.mockConnectionStatus = .online(proxyAddress: nil)
            if schedule == "immediate" { started.reset() }
            stateManager = started
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            transaction.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeChatListFilters, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeMarkFeaturedStickerPacksAsSeenOperation(ids: [ItemCollectionId(namespace: 0, id: 1)]))
            return true
        })
        let before = try host.first(account.postbox.transaction(r7fEntries))
        let phases = Atomic(value: R7FolderPhases())
        let coreIdle = Atomic(value: false)
        let idleSubscription = stateManager?.isUpdating.start(next: { updating in
            _ = coreIdle.swap(!updating)
        })
        defer { idleSubscription?.dispose() }
        let cleanup = XCTestExpectation(description: "The foreign folder-log entry was removed")
        let pull = XCTestExpectation(description: "The dialog-filter pull was dispatched")
        let logSubscription = account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatListFilters, filterByPeerId: PeerId(0), limit: 10).start(next: { view in
            let entries = view.entries.map { r7fName($0.contents) }
            var queued = false
            var cleaned = false
            _ = phases.modify { previous in
                var current = previous
                queued = !previous.pullQueued && entries.contains("pull")
                cleaned = !previous.foreignCleaned && !entries.contains("foreign")
                current.pullQueued = current.pullQueued || queued
                current.foreignCleaned = current.foreignCleaned || cleaned
                return current
            }
            if (queued && schedule == "queued") || (cleaned && schedule == "cleaned") { releaseDifference() }
            if cleaned { cleanup.fulfill() }
        })
        defer { logSubscription.dispose() }
        engine.route("messages.getDialogFilters") { _ in
            var first = false
            _ = phases.modify { previous in
                var current = previous
                first = previous.foreignPresentAtFirstPull == nil
                if first { current.foreignPresentAtFirstPull = !previous.foreignCleaned }
                return current
            }
            if first { pull.fulfill() }
            return .gatedError(filterReplyGate, 400, "UNEXPECTED_FOLDER_REPLY_RELEASE")
        }
        let deadline = DispatchTime.now() + .seconds(25)
        let remaining = {
            let now = DispatchTime.now().uptimeNanoseconds
            return now < deadline.uptimeNanoseconds ? Double(deadline.uptimeNanoseconds - now) / 1_000_000_000 : 0
        }
        let loop = managedChatListFilters(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: stateManager)
        let subscription = MetaDisposable()
        defer { subscription.dispose() }
        let beforeOutboxRead = Atomic<[String]?>(value: nil)
        if schedule == "coalesced" {
            let manager = try XCTUnwrap(stateManager)
            let idle = XCTestExpectation(description: "Startup catch-up reached idle")
            let idleBarrier = (manager.isUpdating |> filter { !$0 } |> take(1)).start(next: { _ in idle.fulfill() })
            defer { idleBarrier.dispose() }
            manager.reset()
            releaseDifference()
            if XCTWaiter.wait(for: [idle], timeout: remaining()) == .completed {
                let drained = XCTestExpectation(description: "Folder view reached the manager before the outbox read")
                let postboxBarrier = account.postbox.transaction { _ in
                    subscription.set(loop.start())
                    return account.postbox.transaction { transaction -> [String]? in
                        let reachedManager = DispatchSemaphore(value: 0)
                        let priorityOpen = Atomic(value: false)
                        let probe = manager.priorityProbe().start(next: { priority in
                            _ = priorityOpen.swap(!priority.held)
                            reachedManager.signal()
                        })
                        defer { probe.dispose() }
                        guard reachedManager.wait(timeout: deadline) == .success, priorityOpen.with({ $0 }) else { return nil }
                        return r7fEntries(transaction)
                    }
                } |> switchToLatest
                let barrierSubscription = postboxBarrier.start(next: { entries in
                    _ = beforeOutboxRead.swap(entries)
                    drained.fulfill()
                })
                defer { barrierSubscription.dispose() }
                _ = XCTWaiter.wait(for: [drained], timeout: remaining())
            }
        } else {
            if schedule != "immediate" { stateManager?.reset() }
            subscription.set(loop.start())
        }
        let completed = XCTWaiter.wait(for: [cleanup, pull], timeout: remaining()) == .completed
        let observed = phases.with { $0 }
        let after = try host.first(account.postbox.transaction(r7fEntries))
        var result: [String: Any] = [
            "before": before,
            "after": after,
            "foreignLeft": after.filter { $0 == "foreign" }.count,
            "core": stateManager?.usesLeanSyncCore ?? false,
            "completedInTime": completed,
            "pullQueued": observed.pullQueued,
            "foreignCleaned": observed.foreignCleaned,
            "foreignPresentAtFirstPull": observed.foreignPresentAtFirstPull.map { $0 as Any } ?? NSNull(),
            "pulls": engine.payloads("messages.getDialogFilters").count,
            "differenceRequests": engine.payloads("updates.getDifference").count,
            "coreIdle": coreIdle.with { $0 }
        ]
        if schedule == "coalesced" {
            result["beforeOutboxRead"] = beforeOutboxRead.with { value -> Any in value.map { $0 as Any } ?? NSNull() }
        }
        out = result
    }
    return out
}
#endif
