#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias HuskFields = [String: Any]

private func huskRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func huskField<T>(_ input: HuskFields, _ key: String) throws -> T {
    try huskRequire(input[key] as? T)
}

private func huskWait(_ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20)
    while true {
        if ready() { return true }
        if Date() >= deadline { return false }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
}

private func huskChannel(_ id: PeerId) -> TelegramChannel {
    TelegramChannel(id: id, accessHash: .personal(77), title: "C", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private final class HuskProbe {
    let values = Atomic<Int>(value: 0)
    let completed = Atomic<Bool>(value: false)
    let disposable = MetaDisposable()

    func watch<T>(_ signal: Signal<T, NoError>) {
        self.disposable.set(signal.start(next: { _ in
            _ = self.values.modify { $0 + 1 }
        }, completed: {
            _ = self.completed.swap(true)
        }))
    }
}

private func huskSignals(_ tracker: AccountViewTracker, _ peer: PeerId) -> [(String, (HuskProbe) -> Void)] {
    let location = ChatLocationInput.peer(peerId: peer, threadId: nil)
    let history = tracker.aroundMessageHistoryViewForLocation(location, index: .upperBound, anchorIndex: .upperBound, count: 20,
        fixedCombinedReadStates: nil)
    let interest = tracker.aroundMessageOfInterestHistoryViewForLocation(location, count: 20)
    let identified = tracker.aroundIdMessageHistoryViewForLocation(location, count: 20, ignoreRelatedChats: false,
        messageId: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 1))
    let scheduled = tracker.scheduledMessagesViewForLocation(location)
    let quick = tracker.quickReplyMessagesViewForLocation(quickReplyId: 3)
    let pending = tracker.pendingQuickReplyMessagesViewForLocation(shortcut: "hi")
    let welcome = tracker.welcomeMessagesViewForLocation(peerId: peer)
    let peerView = tracker.peerView(peer)
    let calls = tracker.callListView(type: .all, index: MessageIndex.absoluteUpperBound(), count: 20)
    let unseen = tracker.unseenPersonalMessagesAndReactionCount(peerId: peer, threadId: nil)
    let tail = tracker.tailChatListView(groupId: .root, count: 20)
    let around = tracker.aroundChatListView(groupId: .root, index: ChatListIndex.absoluteUpperBound, count: 20)
    return [
        ("history", { $0.watch(history) }), ("interest", { $0.watch(interest) }), ("identified", { $0.watch(identified) }),
        ("scheduled", { $0.watch(scheduled) }), ("quick", { $0.watch(quick) }), ("pending", { $0.watch(pending) }),
        ("welcome", { $0.watch(welcome) }), ("peer", { $0.watch(peerView) }), ("calls", { $0.watch(calls) }),
        ("unseen", { $0.watch(unseen) }), ("tail", { $0.watch(tail) }), ("around", { $0.watch(around) })
    ]
}

func observeLinkedViewmoreReleased(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let mode: String = try huskField(input, "mode")
    var result: HuskFields = [:]
    try host.withAccount { base, engine in
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("viewmore-husk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false,
            useCaches: false, removeDatabaseOnError: true,
            accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        try host.seedUsers([5], in: base)
        let peer = PeerId(5)
        let core = mode == "abandoned"
        var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 2), basePath: base.basePath,
            testingEnvironment: true, postbox: base.postbox, network: base.network, networkArguments: base.networkArguments,
            peerId: base.peerId, auxiliaryMethods: base.auxiliaryMethods, supplementary: true, isSupportUser: false,
            syncCoreVariant: core ? .core : .old)
        weak var observedAccount = account
        weak var observedTracker = account?.viewTracker
        var probes: [String: HuskProbe] = [:]
        defer {
            for probe in probes.values {
                probe.disposable.dispose()
            }
        }
        if mode == "abandoned" {
            let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(50))
            let method = "updates.getChannelDifference"
            let gate = DispatchGroup()
            gate.enter()
            let replies: [[UInt8]] = try huskField(input, "replies")
            engine.enqueue(method, replies.enumerated().map { index, reply in
                index == 0 ? .after(gate, delay: .milliseconds(0), Data(reply)) : .value(Data(reply))
            })
            var opened = false
            defer {
                if !opened { gate.leave() }
            }
            _ = try host.first(base.postbox.transaction { transaction -> Bool in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: base.peerId,
                    state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                updatePeersCustom(transaction: transaction, peers: [huskChannel(channel)], update: { _, updated in updated })
                transaction.updatePeerChatListInclusion(channel, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
                transaction.setPeerChatState(channel, state: ChannelState(pts: 100, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                return true
            })
            account?.stateManager.reset()
            let retained = account?.stateManager
            do {
                let tracker = try huskRequire(account?.viewTracker)
                _ = tracker.polledChannel(peerId: channel).start()
                guard huskWait({ engine.payloads(method).count >= 1 }) else { throw CocoaError(.featureUnsupported) }
            }
            account = nil
            result["released"] = huskWait { observedAccount == nil && observedTracker == nil }
            opened = true
            gate.leave()
            let pts: () -> Int32 = {
                (try? host.first(base.postbox.transaction { transaction in
                    (transaction.getPeerChatState(channel) as? ChannelState)?.pts ?? 0
                })) ?? 0
            }
            result["polled"] = huskWait { engine.payloads(method).count >= 2 }
            let expected: Int32 = try huskField(input, "pts")
            _ = huskWait { pts() == expected }
            result["pts"] = pts()
            withExtendedLifetime(retained) {}
        } else if mode == "inflight" {
            try host.seedUsers([6], in: base)
            let gate = DispatchGroup()
            gate.enter()
            let replies: [[UInt8]] = try huskField(input, "replies")
            engine.enqueue("users.getFullUser", replies.map { .after(gate, delay: .milliseconds(0), Data($0)) })
            var opened = false
            defer {
                if !opened { gate.leave() }
            }
            let probe = HuskProbe()
            probes["peer"] = probe
            do {
                let tracker = try huskRequire(account?.viewTracker)
                probe.watch(tracker.peerView(peer))
                guard huskWait({ engine.payloads("users.getFullUser").count >= 1 }) else { throw CocoaError(.featureUnsupported) }
                tracker.forceUpdateCachedPeerData(peerId: PeerId(6))
                guard huskWait({ engine.payloads("users.getFullUser").count >= 2 }) else { throw CocoaError(.featureUnsupported) }
            }
            if try huskField(input, "release") {
                account = nil
                result["released"] = huskWait { observedAccount == nil && observedTracker == nil }
            }
            opened = true
            gate.leave()
            let stored: () -> [Bool] = {
                (try? host.first(base.postbox.transaction { transaction in
                    [5, 6].map { transaction.getPeerCachedData(peerId: PeerId($0)) != nil }
                })) ?? []
            }
            if account == nil {
                RunLoop.current.run(until: Date().addingTimeInterval(1))
            } else {
                _ = huskWait { stored() == [true, true] }
            }
            result["stored"] = stored()
        } else if mode == "account" {
            let tracker = try huskRequire(account?.viewTracker)
            account = nil
            result["released"] = huskWait { observedAccount == nil }
            for (name, start) in huskSignals(tracker, peer) {
                let probe = HuskProbe()
                probes[name] = probe
                start(probe)
            }
            for (name, signal) in [("stickers", tracker.featuredStickerPacks()), ("emoji", tracker.featuredEmojiPacks())] {
                let probe = HuskProbe()
                probes[name] = probe
                probe.watch(signal |> map { $0.count })
            }
            tracker.updateMarkAllMentionsSeen(peerId: peer, threadId: nil)
            tracker.updateMarkAllReactionsAndPollVotesSeen(peerId: peer, threadId: nil)
            tracker.forceUpdateCachedPeerData(peerId: peer)
            tracker.keepQuickRepliesApproximatelyUpdated()
            tracker.keepBusinessLinksApproximatelyUpdated()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            result["signals"] = probes.mapValues { [$0.values.with { $0 }, $0.completed.with { $0 } ? 1 : 0] as [Any] }
            result["requests"] = ["users.getFullUser", "messages.getQuickReplies", "account.getBusinessChatLinks"].map { engine.payloads($0).count }
        } else {
            var signals: [(String, (HuskProbe) -> Void)] = []
            var hidden: Disposable?
            let filters = Atomic<[Int32]>(value: [])
            let filterDisposable = MetaDisposable()
            defer { filterDisposable.dispose() }
            do {
                let tracker = try huskRequire(account?.viewTracker)
                signals = huskSignals(tracker, peer).filter { $0.0 != "interest" }
                hidden = tracker.addHiddenChatListFilterIds([3, 5])
                filterDisposable.set(tracker.hiddenChatListFilterIds.start(next: { ids in _ = filters.swap(ids.sorted()) }))
            }
            account = nil
            result["released"] = huskWait { observedAccount == nil && observedTracker == nil }
            for (name, start) in signals {
                let probe = HuskProbe()
                probes[name] = probe
                start(probe)
            }
            _ = huskWait { probes.values.allSatisfy { $0.values.with { $0 } > 0 } }
            hidden?.dispose()
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            result["signals"] = probes.mapValues { $0.values.with { $0 } > 0 }
            result["hidden"] = filters.with { $0 }
        }
    }
    return result
}
#endif
