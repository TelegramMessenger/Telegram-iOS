#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func z3cRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func z3cData(_ value: Any) throws -> Data {
    Data(try z3cRequire(value as? [NSNumber]).map(\.uint8Value))
}

private func z3cWait(_ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20)
    while true {
        if ready() { return true }
        if Date() >= deadline { return false }
        Thread.sleep(forTimeInterval: 0.01)
    }
}

private func z3cTrackerQueue(_ tracker: AccountViewTracker) throws -> Queue {
    try z3cRequire(Mirror(reflecting: tracker).children.first(where: { $0.label == "queue" })?.value as? Queue)
}

private final class Z3cQueueHold {
    private let entered = DispatchSemaphore(value: 0)
    private let resume = DispatchSemaphore(value: 0)
    private var held = false

    func hold(_ queue: Queue) throws {
        let entered = self.entered
        let resume = self.resume
        queue.async {
            entered.signal()
            resume.wait()
        }
        self.held = true
        guard entered.wait(timeout: .now() + 20) == .success else { throw CocoaError(.featureUnsupported) }
    }

    func release() {
        if self.held {
            self.held = false
            self.resume.signal()
        }
    }
}

private func z3cChannel(_ id: PeerId) -> TelegramChannel {
    TelegramChannel(id: id, accessHash: .personal(77), title: "C", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func z3cAccountManager(_ directory: URL) -> AccountManager<TelegramAccountManagerTypes> {
    AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false,
        useCaches: false, removeDatabaseOnError: true,
        accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
}

func observeLinkedZ3cReleased(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let mode = try z3cRequire(input["mode"] as? String)
    var result: [String: Any] = [:]
    try host.withAccount { base, engine in
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("z3c-released-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = z3cAccountManager(directory)
        defer { host.drainManager(manager) }

        if mode == "premium" {
            let stateManager = AccountStateManager(accountPeerId: base.peerId, accountManager: manager, postbox: base.postbox,
                network: base.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false),
                applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: base.auxiliaryMethods,
                ignoresShortSentMessages: false, syncCoreVariant: .old)
            var tasks: AccountTaskManager? = AccountTaskManager(accountId: AccountRecordId(rawValue: 2), stateManager: stateManager,
                accountManager: manager, appVersion: "1", polledChannel: { _ in .never() },
                mediaReferenceRevalidationContext: MediaReferenceRevalidationContext(), isMainApp: false, testingEnvironment: true)
            defer {
                tasks = nil
                Account.sharedQueue.sync {}
            }
            Account.sharedQueue.sync {}
            if try z3cRequire(input["release"] as? Bool) {
                tasks = nil
                Account.sharedQueue.sync {}
            }
            Account.sharedQueue.sync {
                stateManager.isPremiumUpdated?()
            }
            if tasks != nil {
                _ = z3cWait { engine.payloads("messages.getTopReactions").count >= 1 }
            } else {
                Thread.sleep(forTimeInterval: 1)
            }
            result["requests"] = engine.payloads("messages.getTopReactions").map { $0.map { Int($0) } }
            withExtendedLifetime(tasks) {}
            return
        }

        try host.seedUsers([5, 6], in: base)
        var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 2), basePath: base.basePath,
            testingEnvironment: true, postbox: base.postbox, network: base.network, networkArguments: base.networkArguments,
            peerId: base.peerId, auxiliaryMethods: base.auxiliaryMethods, supplementary: true, isSupportUser: false,
            syncCoreVariant: .old)
        weak var observedAccount = account
        weak var observedTracker = account?.viewTracker
        let queue = try z3cTrackerQueue(try z3cRequire(account?.viewTracker))
        let hold = Z3cQueueHold()
        defer { hold.release() }
        let views = Atomic<Int>(value: 0)
        let probe = MetaDisposable()
        defer { probe.dispose() }
        let replies = try (input["replies"] as? [Any] ?? []).map(z3cData)
        let gate = DispatchGroup()
        gate.enter()
        var opened = false
        let open = {
            if !opened {
                opened = true
                gate.leave()
            }
        }
        defer { open() }
        let watchPeer: () -> Void = {
            guard let tracker = account?.viewTracker else { return }
            probe.set(tracker.peerView(PeerId(5)).start(next: { _ in
                _ = views.modify { $0 + 1 }
            }))
        }
        let release: () -> Bool = {
            account = nil
            return z3cWait { observedAccount == nil }
        }
        let stored: () -> [Bool] = {
            (try? host.first(base.postbox.transaction { transaction in
                [5, 6].map { transaction.getPeerCachedData(peerId: PeerId($0)) != nil }
            })) ?? []
        }

        if mode == "viewAfterAccount" {
            engine.enqueue("users.getFullUser", replies.map { .value($0) })
            try hold.hold(queue)
            watchPeer()
            guard z3cWait({ views.with { $0 } >= 1 }) else { throw CocoaError(.featureUnsupported) }
            let releases = try z3cRequire(input["release"] as? Bool)
            if releases {
                result["accountReleased"] = release()
            }
            hold.release()
            if releases {
                result["trackerReleased"] = z3cWait { observedTracker == nil }
            } else {
                _ = z3cWait { stored().first == true }
            }
            result["requests"] = engine.payloads("users.getFullUser").count
            result["stored"] = stored()
        } else if mode == "fetchedAfterTracker" {
            engine.enqueue("users.getFullUser", replies.map { .after(gate, delay: .milliseconds(0), $0) })
            let settings = try z3cData(try z3cRequire(input["settings"]))
            engine.enqueue("messages.getPeerSettings", [.value(settings), .value(settings)])
            watchPeer()
            guard z3cWait({ engine.payloads("users.getFullUser").count >= 1 }) else { throw CocoaError(.featureUnsupported) }
            account?.viewTracker.forceUpdateCachedPeerData(peerId: PeerId(6))
            guard z3cWait({ engine.payloads("users.getFullUser").count >= 2 }) else { throw CocoaError(.featureUnsupported) }
            try hold.hold(queue)
            probe.set(nil)
            open()
            result["fetched"] = z3cWait { stored() == [true, true] }
            Thread.sleep(forTimeInterval: 1)
            result["accountReleased"] = release()
            hold.release()
            result["trackerReleased"] = z3cWait { observedTracker == nil }
            result["requests"] = engine.payloads("users.getFullUser").count
        } else {
            let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(50))
            let method = "updates.getChannelDifference"
            engine.enqueue(method, replies.map { .after(gate, delay: .milliseconds(0), $0) })
            _ = try host.first(base.postbox.transaction { transaction -> Bool in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: base.peerId,
                    state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                updatePeersCustom(transaction: transaction, peers: [z3cChannel(channel)], update: { _, updated in updated })
                transaction.updatePeerChatListInclusion(channel, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
                transaction.setPeerChatState(channel, state: ChannelState(pts: 100, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                return true
            })
            let retained = account?.stateManager
            do {
                let tracker = try z3cRequire(account?.viewTracker)
                _ = tracker.polledChannel(peerId: channel).start()
            }
            guard z3cWait({ engine.payloads(method).count >= 1 }) else { throw CocoaError(.featureUnsupported) }
            try hold.hold(queue)
            open()
            let pts: () -> Int32 = {
                (try? host.first(base.postbox.transaction { transaction in
                    (transaction.getPeerChatState(channel) as? ChannelState)?.pts ?? 0
                })) ?? 0
            }
            let expected = try z3cRequire(input["pts"] as? NSNumber).int32Value
            _ = z3cWait { pts() == expected }
            Thread.sleep(forTimeInterval: 3)
            result["accountReleased"] = release()
            hold.release()
            result["trackerReleased"] = z3cWait { observedTracker == nil }
            result["pts"] = pts()
            result["requests"] = engine.payloads(method).count
            withExtendedLifetime(retained) {}
        }
    }
    return result
}
#endif
