#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func x5ExecEvents<Host: SyncCoreHosting>(_ host: Host, queue: Queue, state: SyncCoreAccountState, attach: (Host) -> Void) {
    queue.sync {
        host.feed(.storeChanged(stored: state))
        host.feed(.pushed(groups: [.withPts(updates: [], peers: NSObject())], source: NSObject()))
    }
    Thread.sleep(forTimeInterval: 0.5)
    queue.sync {
        attach(host)
        for n in 0 ..< 8 {
            host.feed(.committed(token: SyncCoreToken(n: UInt64(n)), result: .applied(events: NSString(string: "x"), forcesPoll: false)))
        }
    }
    Thread.sleep(forTimeInterval: 0.5)
}

private func x5ExecDrain(_ account: Account, _ queue: Queue) {
    for _ in 0 ..< 3 {
        let barrier = DispatchSemaphore(value: 0)
        let _ = account.postbox.transaction { _ in
            barrier.signal()
        }.start()
        let _ = barrier.wait(timeout: .now() + 2.0)
        queue.sync {}
    }
    Thread.sleep(forTimeInterval: 2.0)
}

func observeLinkedX5ExecTraps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let item = input["item"] as! String
    let single = input["single"] as? Bool ?? false
    try host.withAccount { account, _ in
        let base = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory(), isDirectory: true)
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: base.appendingPathComponent("x5-exec-\(UUID().uuidString)").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "x5.exec")
        var impl: AccountStateManager.Impl!
        var core: SyncCoreHosting!
        queue.sync {
            impl = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: single ? .oneMachine : .core, refsSkeletons: SyncCoreRefsSkeletons())
            core = impl.core
        }
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(710))
        let channel = TelegramChannel(id: channelId, accessHash: .personal(101), title: "C", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
        })
        let stored = SyncCoreAccountState(pts: 10, qts: 1, date: 100, seq: 1)
        let planned = SyncCoreAccountState(pts: 999, qts: 1, date: 100, seq: 1)
        let token = SyncCoreToken(n: 5000)
        if item == "events" {
            if single {
                var events: SyncCoreHost2!
                queue.sync { events = SyncCoreHost2(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp) }
                x5ExecEvents(events, queue: queue, state: stored, attach: { $0.impl = impl })
            } else {
                var events: SyncCoreHost!
                queue.sync { events = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp) }
                x5ExecEvents(events, queue: queue, state: stored, attach: { $0.impl = impl })
            }
        }
        queue.sync {
            switch item {
            case "events":
                break
            case "batch_no_state":
                impl.syncCoreCommit(core, token: token, plan: SyncCoreWritePlan(origin: .batch, guard: .noState, sources: [], merges: [], messages: [], updates: [], updatesDate: nil, state: nil))
            case "first_launch":
                impl.syncCoreFirstLaunchCommit(core, token: token, batch: SyncCoreToken(n: 5001), state: stored)
            case "audit_account":
                let box = SyncCoreDifferenceBox(difference: .differenceEmpty(.init(date: 101, seq: 1)), sentAt: FetchedAnswerAge.now())
                impl.syncCoreCommit(core, token: token, plan: SyncCoreWritePlan(origin: .difference, guard: .state(s: stored), sources: [box], merges: [], messages: [], updates: [], updatesDate: nil, state: planned))
            case "channel_no_answer":
                impl.syncCoreChannelCommit(core, token: token, plan: SyncCoreChannelWritePlan(origin: .difference, channel: SyncCoreChannelId(710), guard: nil, sources: [], messages: [], updates: [], hole: nil, state: SyncCoreChannelState(pts: 5, invalidated: nil)))
            case "audit_channel":
                impl.syncCoreChannelCommit(core, token: token, plan: SyncCoreChannelWritePlan(origin: .difference, channel: SyncCoreChannelId(710), guard: nil, sources: [SyncCoreChannelDifferenceBox(difference: .channelDifferenceEmpty(.init(flags: 1, pts: 5, timeout: nil)))], messages: [], updates: [], hole: nil, state: SyncCoreChannelState(pts: 999, invalidated: nil)))
            case "counters":
                impl.syncCoreCountersCommit(core, token: token, plan: .confirmed(keys: [], content: NSObject()))
            case "read_state":
                impl.syncCoreReadStateCommit(core, token: token, plan: .pushed(key: SyncCoreReadStateKey(peer: 7, thread: nil), mark: 0, content: NSObject()))
            default:
                impl.syncCoreRefsCommit(core, token: token, plan: .resolved(key: SyncCoreRefsSlot(peer: 0, kind: 4).key, gen: 1, content: NSObject()), settled: [])
            }
        }
        x5ExecDrain(account, queue)
        queue.sync {
            core = nil
            impl = nil
        }
    }
    return "returned"
}
#endif
