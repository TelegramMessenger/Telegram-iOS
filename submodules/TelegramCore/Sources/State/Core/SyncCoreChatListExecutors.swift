import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

// The chat-list machine's executors on the core path (M4 Task 6, `docs/state-sync.md`, "The core path"): a hole's page
// (`fetchChatListAttempt`, each request once: the machine retries), and its commit, guarded by its hole in the write's
// own transaction (`writeFetchedChatListPage`, as `fetchChatListHole` writes it, but no channel state: a page's channel
// pts go to the channel machine as hints). `ManagedChatListHoles` feeds the holes its views show instead of filling them.

/// A chat-list hole as the machine knows it: its list, and its index as three numbers that order as the index
/// (`ManagedChatListHoles` fills the highest first) and give the index back.
struct SyncCoreChatListHoleKey: Hashable {
    let folder: UInt64
    let timestamp: UInt64
    let messageId: UInt64
    let peer: UInt64

    init(_ entry: ChatListHolesEntry) {
        let index = entry.hole.index
        self.folder = UInt64(UInt32(bitPattern: entry.groupId.rawValue))
        self.timestamp = UInt64(UInt32(bitPattern: index.timestamp))
        self.messageId = (UInt64(UInt32(bitPattern: index.id.namespace)) << 32) | UInt64(UInt32(bitPattern: index.id.id))
        self.peer = UInt64(bitPattern: index.id.peerId.toInt64())
    }

    init(_ hole: SyncCoreChatListHole) {
        self.folder = hole.folder
        self.timestamp = hole.index.timestamp
        self.messageId = hole.index.messageId
        self.peer = hole.index.peer
    }

    var hole: SyncCoreChatListHole {
        return SyncCoreChatListHole(folder: self.folder, index: SyncCoreChatListHoleIndex(timestamp: self.timestamp,
            messageId: self.messageId, peer: self.peer))
    }

    /// The entry back from its key.
    var entry: ChatListHolesEntry? {
        let groupId = PeerGroupId(rawValue: Int32(bitPattern: UInt32(truncatingIfNeeded: self.folder)))
        let peerId = PeerId(Int64(bitPattern: self.peer))
        let namespace = Int32(bitPattern: UInt32(truncatingIfNeeded: self.messageId >> 32))
        let id = Int32(bitPattern: UInt32(truncatingIfNeeded: self.messageId))
        let timestamp = Int32(bitPattern: UInt32(truncatingIfNeeded: self.timestamp))
        let index = MessageIndex(id: MessageId(peerId: peerId, namespace: namespace, id: id), timestamp: timestamp)
        return ChatListHolesEntry(groupId: groupId, hole: ChatListHole(index: index))
    }
}

/// A page's answer as the commit takes it: the page (nil: `dialogsNotModified`, which closes the hole), its hole, when
/// its first request went out (the age the write checks, `FetchedAnswerAge`) and the account resets committed by then
/// (`chatListResetEpoch`: a reset in between rebuilt the holes, possibly one at this hole's index, so the page writes
/// nothing).
final class SyncCoreChatListPageBox {
    let entry: ChatListHolesEntry
    let fetchedChats: FetchedChatList?
    let fetchStartedAt: Double
    let resetEpoch: Int
    /// The folder changes noted before the request went out (`Transaction.chatListFolderChangeMark`): a chat whose folder
    /// changes later gets no folder from the page.
    let folderChangeMark: Int64
    /// The pinned lists' server writes noted before the request went out (`Transaction.pinnedItemsServerWriteMark`;
    /// owner, 2026-11-05: "Epoch guard, both (Recommended)").
    let pinnedWriteMark: Int64
    /// The counter changes noted before the request went out (`Transaction.messageCounterChangeMark`).
    let counterMark: Int64

    init(entry: ChatListHolesEntry, fetchedChats: FetchedChatList?, fetchStartedAt: Double, resetEpoch: Int, folderChangeMark: Int64, pinnedWriteMark: Int64, counterMark: Int64) {
        self.entry = entry
        self.fetchedChats = fetchedChats
        self.fetchStartedAt = fetchStartedAt
        self.resetEpoch = resetEpoch
        self.folderChangeMark = folderChangeMark
        self.pinnedWriteMark = pinnedWriteMark
        self.counterMark = counterMark
    }
}

/// A chat-list request's error: every one is definite, and the machine retries it with the backoff (the owner's
/// decision for getDialogs, spec 7's liveness assumption).
func syncCoreChatListFailure(_ error: MTRpcError) -> SyncCoreChatListAnswer {
    return .failed(error: .definite(code: UInt64(clamping: error.errorCode), description: error.errorDescription))
}

extension AccountStateManager.Impl {
    /// `send`: the hole's page from its index (`fetchChatListHole`'s request), each request once.
    func syncCoreChatListSend(_ host: any SyncCoreHosting, token: SyncCoreToken, entry: ChatListHolesEntry) {
        let queue = self.queue
        let location: FetchChatListLocation
        switch entry.groupId {
        case .root:
            location = .general
        case .group:
            location = .group(entry.groupId)
        }
        let fetchStartedAt = FetchedAnswerAge.now()
        let resetEpoch = self.chatListResetEpoch.with { $0 }
        let accountPeerId = self.accountPeerId
        let postbox = self.postbox
        let network = self.network
        let signal = postbox.transaction { transaction -> (folder: Int64, pinned: Int64, counters: Int64) in
            return (transaction.chatListFolderChangeMark(), transaction.pinnedItemsServerWriteMark(), transaction.messageCounterChangeMark())
        }
        |> castError(MTRpcError.self)
        |> mapToSignal { marks in
            return fetchChatListAttempt(accountPeerId: accountPeerId, postbox: postbox, network: network, location: location, upperBound: entry.hole.index, hash: 0, limit: chatListPageLimit(location: location, upperBound: entry.hole.index), retries: false, resolvesEmoji: !SyncCoreHost.storesFirst)
            |> map { fetchedChats in
                return (fetchedChats, marks)
            }
        }
        host.chatListInFlight(token).set(signal.start(next: { [weak host] fetchedChats, marks in
            queue.async {
                // `dialogsNotModified` crosses as a page without chats too, so its commit is guarded by the reset epoch.
                let answer: SyncCoreChatListAnswer = .page(content: SyncCoreChatListPageBox(entry: entry, fetchedChats: fetchedChats, fetchStartedAt: fetchStartedAt, resetEpoch: resetEpoch, folderChangeMark: marks.folder, pinnedWriteMark: marks.pinned, counterMark: marks.counters))
                host?.feedChatList(.answered(token: token, answer: answer))
            }
        }, error: { [weak host] error in
            queue.async {
                host?.feedChatList(.answered(token: token, answer: syncCoreChatListFailure(error)))
            }
        }))
    }

    /// `commit`: the page written in one transaction, guarded by the account resets since it was sent (none, or it
    /// writes nothing and is asked again: a reset rebuilt the holes, possibly at the same index), by its hole (still in
    /// the store) and by its age (an answer too old to store writes nothing: the hole is asked again);
    /// `dialogsNotModified` closes the hole under the same guards. The
    /// page's channel pts go to the channel machine (a too-long push carrying the pts: a poll unless the channel is
    /// past it), never into the store.
    func syncCoreChatListCommit(_ host: any SyncCoreHosting, token: SyncCoreToken, plan: SyncCoreChatListPlan) {
        let queue = self.queue
        let postbox = self.postbox
        let accountPeerId = self.accountPeerId
        guard let entry = SyncCoreChatListHoleKey(plan.hole).entry else {
            host.feedChatList(.committed(token: token, result: .holeGone))
            return
        }
        let groupId = entry.groupId
        let hole = entry.hole
        guard let box = plan.content as? SyncCoreChatListPageBox else {
            // Every page crosses with its box (`syncCoreChatListSend`): nothing to write. Asked again, as the view
            // still shows the hole.
            host.feedChatList(.committed(token: token, result: .holeGone))
            host.wantChatListHoleAgain(plan.hole)
            return
        }
        let chatListResetEpoch = self.chatListResetEpoch
        // Read inside the commit's transaction, as the reset counts itself inside its own: one ordered before the other.
        let resetSince: () -> Bool = {
            return chatListResetEpoch.with { $0 } != box.resetEpoch
        }
        let signal: Signal<(SyncCoreChatListCommitResult, Bool, [(PeerId, Int32, SyncCoreChannelState?, Bool)]), NoError>
        if let fetchedChats = box.fetchedChats {
            let openPeers = host.refsOpenPeers
            let skeletons = host.refsSkeletons
            // Stored first (M7b): what the page's messages reference is registered as follow-ups in its transaction.
            signal = withResolvedAssociatedMessagesOrStoringFirst(storesFirst: SyncCoreHost.storesFirst, register: { transaction, messages in
                syncCoreRegisterReferences(transaction: transaction, messages: messages, openPeers: openPeers, skeletons: skeletons)
            }, postbox: postbox, source: .network(self.network), accountPeerId: accountPeerId, parsedPeers: fetchedChats.peers, storeMessages: fetchedChats.storeMessages + fetchedChats.topicTopMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> (SyncCoreChatListCommitResult, Bool, [(PeerId, Int32, SyncCoreChannelState?, Bool)]) in
                if resetSince() {
                    Logger.shared.log("State", "SyncCoreHost: chat list \(groupId) page over \(hole.index): an account reset committed since it was sent, writing nothing")
                    return (.holeGone, true, [])
                }
                if !transaction.allChatListHoles(groupId: groupId).contains(hole) {
                    Logger.shared.log("State", "SyncCoreHost: chat list \(groupId) page over \(hole.index): the hole is gone, writing nothing")
                    return (.holeGone, false, [])
                }
                if FetchedAnswerAge.isTooOldToStore(answeredAt: box.fetchStartedAt) {
                    Logger.shared.log("State", "SyncCoreHost: chat list \(groupId) page over \(hole.index): the answers are too old to store, writing nothing")
                    return (.holeGone, true, [])
                }
                writeFetchedChatListPage(transaction: transaction, accountPeerId: accountPeerId, groupId: groupId, hole: hole, fetchedChats: fetchedChats, additionalPeers: additionalPeers, additionalMessages: additionalMessages, fetchStartedAt: box.fetchStartedAt, folderChangeMark: box.folderChangeMark, pinnedWriteMark: box.pinnedWriteMark, writesChannelStates: false, counterMark: box.counterMark)
                var hints: [(PeerId, Int32, SyncCoreChannelState?, Bool)] = []
                for (peerId, pts) in fetchedChats.channelStates {
                    let stored = (transaction.getPeerChatState(peerId) as? ChannelState).map(SyncCoreChannelState.init)
                    let reachable = transaction.getPeer(peerId).flatMap { apiInputChannel($0) } != nil
                    hints.append((peerId, pts, stored, reachable))
                }
                return (.applied, false, hints)
            })
        } else {
            signal = postbox.transaction { transaction -> (SyncCoreChatListCommitResult, Bool, [(PeerId, Int32, SyncCoreChannelState?, Bool)]) in
                if resetSince() {
                    Logger.shared.log("State", "SyncCoreHost: chat list \(groupId) not modified over \(hole.index): an account reset committed since it was sent, closing nothing")
                    return (.holeGone, true, [])
                }
                if !transaction.allChatListHoles(groupId: groupId).contains(hole) {
                    return (.holeGone, false, [])
                }
                transaction.replaceChatListHole(groupId: groupId, index: hole.index, hole: nil)
                return (.applied, false, [])
            }
        }
        host.chatListInFlight(token).set(signal.start(next: { [weak self, weak host] result, askAgain, hints in
            queue.async {
                guard let host else {
                    return
                }
                if host.observes {
                    host.pageCommitted(.chatList(input: .committed(token: token, result: result)), positions: hints.map { peerId, pts, stored, reachable in
                        SyncCoreOnePosition(channel: SyncCoreChannelId(peerId.id._internalGetInt64Value()), stored: stored, reachable: reachable, pts: syncCoreField(pts), source: SyncCoreGroupsBox(groups: []))
                    })
                } else {
                    for (peerId, pts, stored, reachable) in hints {
                        host.feedChannel(.pushed(group: .tooLong(channel: SyncCoreChannelId(peerId.id._internalGetInt64Value()), stored: stored, reachable: reachable, pts: syncCoreField(pts)), source: SyncCoreGroupsBox(groups: [])))
                    }
                    host.feedChatList(.committed(token: token, result: result))
                }
                if case .applied = result, groupId == .root {
                    // A page of the root list moved its top: the first page is read again (M7).
                    self?.syncCorePriorityReadFirstPage(host)
                }
                // An answer too old to store, or sent before an account reset, wrote nothing and the machine forgot
                // its hole, which the view may still show (the reset can put one back at the same index): it is
                // wanted again (`fetchChatListHole` fetches a too-old page again too).
                if askAgain {
                    host.wantChatListHoleAgain(plan.hole)
                }
            }
        }))
    }
}
