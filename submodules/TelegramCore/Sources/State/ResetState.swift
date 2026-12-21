import Foundation
import SwiftSignalKit
import Postbox
internal import TelegramApi

/// What the reset's transaction writes from the network.
private struct FetchedAccountReset {
    let chats: FetchedChatList
    /// When the reset sent its first request (`FetchedAnswerAge.now()`): no answer it writes is older.
    let fetchStartedAt: Double
    /// The mark of the pinned lists' server writes when its requests went out (`setServerPinnedItemIds(since:)`).
    let pinnedWriteMark: Int64
    /// A first launch's folders, from its batch (`storeFirstLaunchFolders`); nil for the reset's own fetch.
    let folders: FirstLaunchFolders?
}

/// The account reset after `updates.differenceTooLong` (spec section 3 of the differenceTooLong design).
/// Fetches the first chat-list page, the pinned chats and the first page of each folder they reference; then,
/// in one transaction, puts a hole over every non-secret chat's history, rebuilds the chat list from the
/// answers, deletes the ghost tail (the stored messages above a fetched dialog's top message, but a channel's, and, on
/// the core path, a private chat's or basic group's when the account's stored pts is past `pts`) and moves the stored
/// pts to `pts`, the one differenceTooLong carried (the core path keeps a higher one). qts, date and seq stay, so the caller's next
/// getDifference still fetches the gap's secret-chat messages and dated updates (G10). Nothing is written until
/// every answer is in. The caller polls again afterwards.
///
/// A top message or reply target deleted while the answers were in flight is not stored again (owner decision D2,
/// `fetchedMessagesWithoutRecentDeletions`). Answers older than the record of recent deletions keeps one when the
/// transaction runs write nothing; then the reset starts again from the chat list (`FetchedAnswerAge`), after
/// `FetchedAnswerAge.staleRestartDelay` for its place in the row (`staleRestarts`, which callers leave at 0). It
/// never gives up.
///
/// The core path (M4): `keepsHigherStoredPts` keeps a stored pts that another writer (the notification extension) moved
/// past `pts` while the reset was in flight, instead of lowering it (D-e). A channel's stored pts above its dialog's is
/// kept on both paths (the core path's channel machine, decision 3; the no-hidden-gap design's R4: no channel pts is
/// lowered); `wroteChannels` is told, inside the
/// transaction, which channels' states it moved, for the channel machine (`storeChanged`, M3's follow-up 4).
/// `registerReferences` (the core path, M7b): the page is stored first and what its messages reference is registered as
/// follow-ups in the reset's transaction; nil resolves it before the write.
/// `installing` (the core path's first launch, M8a): the record has no inner state yet, and the reset installs this one,
/// getState's whole state, with the first page in its one transaction. It writes nothing at all unless the record is
/// still there without an inner state (another writer, or no record): the caller reads what is stored.
/// `requiresInnerState` (the core path's differenceTooLong reset, M8a): it writes nothing at all into a record without an
/// inner state, which has no pts to continue from (a page without a state is no store the sync core proves anything of).
/// `prefetched` (the core path's first launch, M8b): the page its batch fetched with the state, with when the batch went
/// out and the pinned lists' write mark before it, and the account's folders it fetched too (stored in the same
/// transaction, `storeFirstLaunchFolders`); the reset sends no request of its own. Its forum topics were not
/// resolved first: the ones neither stored nor carried in full are follow-ups registered in the write's transaction
/// (`pendingForumThreadInfos`). Answers too old to store write nothing and complete (the core sends the batch again)
/// instead of fetching again.
func _internal_resetAccountState(postbox: Postbox, network: Network, accountPeerId: PeerId, pts: Int32, staleRestarts: Int = 0, keepsHigherStoredPts: Bool = false, installing: AuthorizedAccountState.State? = nil, requiresInnerState: Bool = false, prefetched: (chats: FetchedChatList, fetchStartedAt: Double, pinnedWriteMark: Int64, folders: FirstLaunchFolders?)? = nil, wroteChannels: ((Set<PeerId>) -> Void)? = nil, registerReferences: ((Transaction, [StoreMessage]) -> Void)? = nil, followUps: DisposableSet? = nil) -> Signal<Never, NoError> {
    precondition(installing == nil || !keepsHigherStoredPts, "a first launch has no stored pts to keep")
    precondition(installing == nil || !requiresInnerState, "a first launch has no inner state")
    precondition(prefetched == nil || installing != nil, "only a first launch's batch prefetches the page")
    let fetchedReset: Signal<FetchedAccountReset, NoError>
    if let prefetched {
        fetchedReset = .single(FetchedAccountReset(chats: prefetched.chats, fetchStartedAt: prefetched.fetchStartedAt, pinnedWriteMark: prefetched.pinnedWriteMark, folders: prefetched.folders))
    } else {
        fetchedReset = fetchAccountResetPage(postbox: postbox, network: network, accountPeerId: accountPeerId, resolvesEmoji: registerReferences == nil)
    }
    return fetchedReset
    |> mapToSignal { fetched -> Signal<Never, NoError> in
        return writeAccountReset(postbox: postbox, network: network, accountPeerId: accountPeerId, pts: pts, staleRestarts: staleRestarts, keepsHigherStoredPts: keepsHigherStoredPts, installing: installing, requiresInnerState: requiresInnerState, prefetched: prefetched != nil, fetched: fetched, wroteChannels: wroteChannels, registerReferences: registerReferences, followUps: followUps)
    }
}

/// The reset's write of a page a test built, as `_internal_resetAccountState` writes the page it fetched (no first
/// launch, nothing prefetched): differential test 6 (C4b.2a) runs the account reset's own write over one chat.
func _internal_writeAccountResetForTesting(postbox: Postbox, network: Network, accountPeerId: PeerId, pts: Int32, keepsHigherStoredPts: Bool, chats: FetchedChatList, pinnedWriteMark: Int64, followUps: DisposableSet) -> Signal<Never, NoError> {
    return writeAccountReset(postbox: postbox, network: network, accountPeerId: accountPeerId, pts: pts, staleRestarts: 0, keepsHigherStoredPts: keepsHigherStoredPts, installing: nil, requiresInnerState: false, prefetched: false, fetched: FetchedAccountReset(chats: chats, fetchStartedAt: FetchedAnswerAge.now(), pinnedWriteMark: pinnedWriteMark, folders: nil), wroteChannels: nil, registerReferences: nil, followUps: followUps)
}

/// The reset's own fetch: the root list's first page with its pinned chats and the folders they reference.
private func fetchAccountResetPage(postbox: Postbox, network: Network, accountPeerId: PeerId, resolvesEmoji: Bool) -> Signal<FetchedAccountReset, NoError> {
    // The pinned lists' server writes so far, read before the requests go out (owner, 2026-11-05: "Epoch guard, both
    // (Recommended)").
    return postbox.transaction { transaction -> Int64 in
        return transaction.pinnedItemsServerWriteMark()
    }
    |> mapToSignal { pinnedWriteMark -> Signal<(fetchedChats: FetchedChatList?, fetchStartedAt: Double, pinnedWriteMark: Int64), NoError> in
        // The page is several requests; none of their answers is older than this.
        let fetchStartedAt = FetchedAnswerAge.now()
        // The root list's first page (M7a, the owner: "Yes, make the reset 50 too", both paths): its lower bound becomes
        // the next hole, filled by later pages of 100.
        return fetchChatList(accountPeerId: accountPeerId, postbox: postbox, network: network, location: .general, upperBound: .absoluteUpperBound(), hash: 0, limit: chatListFirstPageLimit, resolvesEmoji: resolvesEmoji)
        |> map { fetchedChats -> (fetchedChats: FetchedChatList?, fetchStartedAt: Double, pinnedWriteMark: Int64) in
            return (fetchedChats: fetchedChats, fetchStartedAt: fetchStartedAt, pinnedWriteMark: pinnedWriteMark)
        }
    }
    |> mapToSignal { answer -> Signal<FetchedAccountReset, NoError> in
        let fetchStartedAt = answer.fetchStartedAt
        guard let fetchedChats = answer.fetchedChats else {
            // messages.dialogsNotModified: there is nothing to reset from. Complete without writing: pts stays
            // where it was, so the cycle's next getDifference meets differenceTooLong again and the reset is
            // retried on the consecutive-reset backoff until a chat list arrives (spec section 3 point 6).
            Logger.shared.log("State", "account reset got messages.dialogsNotModified, keeping the state; the next differenceTooLong retries the reset")
            return .complete()
        }
        return .single(FetchedAccountReset(chats: fetchedChats, fetchStartedAt: fetchStartedAt, pinnedWriteMark: answer.pinnedWriteMark, folders: nil))
    }
}

/// The reset's write of `fetched` (`_internal_resetAccountState`), and its restart after answers too old to store.
private func writeAccountReset(postbox: Postbox, network: Network, accountPeerId: PeerId, pts: Int32, staleRestarts: Int, keepsHigherStoredPts: Bool, installing: AuthorizedAccountState.State?, requiresInnerState: Bool, prefetched: Bool, fetched: FetchedAccountReset, wroteChannels: ((Set<PeerId>) -> Void)?, registerReferences: ((Transaction, [StoreMessage]) -> Void)?, followUps: DisposableSet?) -> Signal<Never, NoError> {
    do {
        let fetchedChats = fetched.chats
        // A prefetched page's forum topics were not resolved first (M8b): the ones its messages are in.
        let unresolvedThreadIds = prefetched ? fetchedChats.forumThreadIds.sorted(by: { lhs, rhs in
            if lhs.peerId != rhs.peerId {
                return lhs.peerId.toInt64() < rhs.peerId.toInt64()
            }
            return lhs.threadId < rhs.threadId
        }) : []
        // Set by a first launch's reset that finds the record has a state by now: it writes nothing, and the follow-ups
        // its page would register (in the same transaction, after the write) are not registered either.
        let writesNothing = Atomic<Bool>(value: false)
        // The messages a private chat or basic group keeps above its top with the account past the reset's pts, with the
        // versions the write left them at: asked about once the write has committed (below).
        let keptToConfirm = Atomic<(ids: [MessageId], versions: [MessageId: UInt32])>(value: ([], [:]))
        let register: ((Transaction, [StoreMessage]) -> Void)? = registerReferences.map { registerReferences in
            return { transaction, messages in
                if !writesNothing.with({ $0 }) {
                    registerReferences(transaction, messages)
                }
            }
        }
        return withResolvedAssociatedMessagesOrStoringFirst(storesFirst: registerReferences != nil, register: register, postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: fetchedChats.peers, storeMessages: fetchedChats.storeMessages + fetchedChats.topicTopMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> Bool in
            if installing != nil {
                // A first launch's reset writes nothing once the record has an inner state (another writer installed
                // one) or is gone; it is done either way, and the caller reads what is stored.
                guard let currentState = transaction.getState() as? AuthorizedAccountState, currentState.state == nil else {
                    Logger.shared.log("State", "first-launch reset: the record has an inner state by now, or none at all; writing nothing")
                    let _ = writesNothing.swap(true)
                    return true
                }
            } else if requiresInnerState {
                guard let currentState = transaction.getState() as? AuthorizedAccountState, currentState.state != nil else {
                    Logger.shared.log("State", "account reset: the record has no inner state; writing nothing")
                    let _ = writesNothing.swap(true)
                    return true
                }
            }
            // Answers older than the record of recent deletions keeps one may predate a deletion it has already
            // forgotten (FetchedAnswerAge): they write nothing, and the reset starts again below.
            if FetchedAnswerAge.isTooOldToStore(answeredAt: fetched.fetchStartedAt) {
                Logger.shared.log("State", "account reset: the answers are \(Int(FetchedAnswerAge.now() - fetched.fetchStartedAt)) s old, older than the record of recent deletions keeps one; writing nothing, fetching the chat list again")
                return false
            }
            // A prefetched page's topics neither stored (before the records are cleared below) nor carried in full: a
            // follow-up registered with the write (M8b).
            var pendingThreadIds: [(PeerId, [Int64])] = []
            for threadId in unresolvedThreadIds {
                if transaction.getMessageHistoryThreadInfo(peerId: threadId.peerId, threadId: threadId.threadId) != nil || fetchedChats.threadInfos[threadId] != nil {
                    continue
                }
                if let last = pendingThreadIds.last, last.0 == threadId.peerId {
                    pendingThreadIds[pendingThreadIds.count - 1].1.append(threadId.threadId)
                } else {
                    pendingThreadIds.append((threadId.peerId, [threadId.threadId]))
                }
            }
            // The topics' records cleared below, kept for their local reads: a topic the answers list again keeps a local
            // read ahead of the server's (`messageHistoryThreadDataKeepingLocalRead`), as the chats' marks are kept.
            var storedThreadData: [PeerAndBoundThreadId: MessageHistoryThreadData] = [:]
            // The root list's pinned chats as they stand, read before every chat is excluded below: a chat pinned locally
            // whose pin is still queued keeps it even when the server's dialogs no longer list the chat (core flip seed
            // 118, M7b; owner: "Fix on both paths (Recommended)").
            let localRootPinnedItemIds = transaction.getPinnedItemIds(groupId: .root)
            // The channels without a state that store messages before this write (none on a first launch): what they keep
            // is unverified once they get a state (the pts loop below).
            var statelessChannelsStoringMessages = Set<PeerId>()
            // The listed channels whose stored pts is at or past their answer's, and those past it (another writer
            // committed after the answer was built), read before anything below writes a channel's state.
            var channelsAtOrPastTheirAnswer = Set<PeerId>()
            var channelsPastTheirAnswer = Set<PeerId>()
            for (peerId, channelPts) in fetchedChats.channelStates {
                if let current = transaction.getPeerChatState(peerId) as? ChannelState, current.pts >= channelPts {
                    channelsAtOrPastTheirAnswer.insert(peerId)
                    if current.pts > channelPts {
                        channelsPastTheirAnswer.insert(peerId)
                    }
                }
            }
            let chatListPeerIds = transaction.chatListGetAllPeerIds()
            for peerId in chatListPeerIds {
                if peerId.namespace == Namespaces.Peer.CloudChannel && transaction.getPeerChatState(peerId) == nil && transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud) != nil {
                    statelessChannelsStoringMessages.insert(peerId)
                }
            }
            // Under the proved writes each chat's write is `writeResetChat`'s, its view read here, before the first write,
            // and each pass's calls applied in that pass below (the holes, the ghost tail's close, the anchors, a channel's
            // close); the stores and the ghost tail's deletions stay the reset's own, made with the messages.
            let provedResets: ProvedResetChats? = ProvedHistoryWrites.current == .lean ? provedAccountResetChats(transaction: transaction, fetchedChats: fetchedChats, chatListPeerIds: chatListPeerIds, accountPastTheAnswer: installing == nil && keepsHigherStoredPts && ((transaction.getState() as? AuthorizedAccountState)?.state.map { $0.pts > pts } ?? false), statelessChannelsStoringMessages: statelessChannelsStoringMessages) : nil
            for peerId in chatListPeerIds {
                if peerId.namespace != Namespaces.Peer.SecretChat {
                    transaction.updatePeerChatListInclusion(peerId, inclusion: .notIncluded)
                }
                
                // Every space (each tag, each stored thread): the no-hidden-gap design's R1. Every chat that ever stored
                // a message is here, listed or not: the chat list's index keeps a row for each.
                if peerId.namespace != Namespaces.Peer.SecretChat && provedResets?.chats[peerId] == nil {
                    transaction.addHoleInEverySpace(peerId: peerId, namespace: Namespaces.Message.Cloud, range: 1 ... (Int32.max - 1))
                }
                // The account's pts jumps: nothing a private chat's or basic group's anchor proved holds any more (the
                // no-hidden-gap design's R4), and in-order delivery would clear this hole down to it. A listed chat's
                // anchor is set to its top below, once the tops are stored; a channel's own pts still orders its
                // history, so its anchor moves with its pts, and down to a top cleared below it
                // (`clearHolesAboveStoredTops`).
                if (peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup) && provedResets?.chats[peerId] == nil {
                    setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .none)
                }
                
                if peerId.namespace == Namespaces.Peer.CloudChannel {
                    if let channel = transaction.getPeer(peerId) as? TelegramChannel, channel.isForumOrMonoForum {
                        // A forum whose stored pts is at or past its answer's has seen every topic change that carries a
                        // pts: its topics' records are kept, and refreshed below; one the reset moves skipped updates, and
                        // its records go, to be taken again with its topic list (owner decision 2026-11-23,
                        // "Keep when at or past"; `testAnAccountResetKeepsTheTopicsOfAForumPastItsAnswer`, `…AtItsAnswer`,
                        // `testAnAccountResetClearsTheTopicsOfAForumItMoves`). Each topic's history is holed either way.
                        let keepsTopics = channelsAtOrPastTheirAnswer.contains(peerId)
                        transaction.setPeerPinnedThreads(peerId: peerId, threadIds: [])
                        let threadIds = transaction.setMessageHistoryThreads(peerId: peerId)
                        for threadId in threadIds {
                            if !keepsTopics {
                                if let data = storedMessageHistoryThreadData(transaction: transaction, peerId: peerId, threadId: threadId) {
                                    storedThreadData[PeerAndBoundThreadId(peerId: peerId, threadId: threadId)] = data
                                }
                                transaction.setMessageHistoryThreadInfo(peerId: peerId, threadId: threadId, info: nil)
                            }
                            transaction.addHole(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
                        }
                        // A topic's read made elsewhere carries no pts and rides the account's stream the gap skipped: each
                        // kept record is refetched in the background, the server's written over it, a local read ahead of
                        // it kept (owner decision 2026-11-23, "Keep + refresh";
                        // `testAnAccountResetRefreshesTheTopicsOfAForumItKeeps`).
                        if keepsTopics && !threadIds.isEmpty {
                            addPendingForumThreadInfos(transaction: transaction, peerId: peerId, threadIds: threadIds, refresh: true)
                        }
                    }
                    transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, _ in nil })
                    transaction.setPeerThreadCombinedState(peerId: peerId, state: nil)
                }
            }
            
            // A listed chat without a chat-list row gets the reset's hole too: one that never stored a message has none,
            // whatever its hole index holds (an empty fill may have emptied it), and anchored at its top, which a deletion
            // in flight leaves unstored, it had nothing at or below the anchor held (the model holes every chat;
            // `testAnAccountResetHolesAListedChatWithoutAChatListRow`).
            let chatListPeerIdSet = Set(chatListPeerIds)
            for peerId in Set(fetchedChats.chatPeerIds).union(fetchedChats.peerGroupIds.keys).union(fetchedChats.topMessageIds.keys).sorted() where peerId.namespace != Namespaces.Peer.SecretChat && !chatListPeerIdSet.contains(peerId) && provedResets?.chats[peerId] == nil {
                transaction.addHoleInEverySpace(peerId: peerId, namespace: Namespaces.Message.Cloud, range: 1 ... (Int32.max - 1))
            }
            // The proved writes' first pass: each chat's hole from 1, a confirming chat's anchor dropped (and a channel's
            // whose dialog lists no top, which the pts loop below drops otherwise).
            provedResets?.apply(transaction: transaction, pass: \.holes)
            
            transaction.removeAllChatListEntries(groupId: .root, exceptPeerNamespace: Namespaces.Peer.SecretChat)
            transaction.removeAllChatListEntries(groupId: .group(1), exceptPeerNamespace: Namespaces.Peer.SecretChat)
            
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: fetchedChats.peers.union(with: additionalPeers))
            _internal_applyFetchedChatInputStates(transaction: transaction, accountPeerId: accountPeerId, inputStates: fetchedChats.inputStates)
            for (thread, draft) in fetchedChats.threadInputStates {
                _internal_applyFetchedDialogDraft(transaction: transaction, accountPeerId: accountPeerId, peerId: thread.peerId, threadId: thread.threadId, draft: draft)
            }

            for (threadMessageId, data) in fetchedChats.threadInfos {
                // A kept topic's record is not written over with the answer's, which is no newer.
                let keptRecord = channelsAtOrPastTheirAnswer.contains(threadMessageId.peerId) && transaction.getMessageHistoryThreadInfo(peerId: threadMessageId.peerId, threadId: threadMessageId.threadId) != nil
                if !keptRecord, let entry = StoredMessageHistoryThreadInfo(messageHistoryThreadDataKeepingLocalRead(stored: storedThreadData[threadMessageId], server: data.data)) {
                    transaction.setMessageHistoryThreadInfo(peerId: threadMessageId.peerId, threadId: threadMessageId.threadId, info: entry)
                }
                writeServerMessageCounters(transaction: transaction, peerId: threadMessageId.peerId, threadId: threadMessageId.threadId, topMessageId: data.topMessageId, counters: ServerMessageCounters(mentions: data.unreadMentionCount, reactions: data.unreadReactionCount, pollVotes: data.unreadPollVoteCount), kind: .reset)
            }
            
            transaction.updateCurrentPeerNotificationSettings(fetchedChats.notificationSettings)
            // A top message or reply target deleted while the answers were in flight is not stored again (owner
            // decision D2): its chat keeps the hole put over its history above, from that top message up, so the
            // chat's next history fill asks the server what is there now. Its chat-list entry takes its index from
            // the newest message still stored (it leaves the list if none is and nothing else includes it), as
            // after a deletion that lands once the top message is stored. Each dialog brings its top message, and a
            // forum's can bring its topics' top messages too (`resolveForumThreads`), stored apart: they clear no hole
            // (the no-hidden-gap design's R3).
            // One edited while the answers were in flight is stored as its edit (owner decision 2026-10-25).
            let topMessages = fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedChats.storeMessages, logTag: "State", logPrefix: "account reset, top messages"), since: fetched.fetchStartedAt, logTag: "State", logPrefix: "account reset, top messages")
            // A listed private chat or basic group the exclusion above did not reach has no anchor either: its top is
            // stored under R2's hole from 1.
            for peerId in fetchedChats.topMessageIds.keys where (peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup) && provedResets?.chats[peerId] == nil {
                setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .none)
            }
            // The account's stored pts past the reset's, kept (`keepsHigherStoredPts`, the core path): another writer
            // moved the account past the answer while the reset ran. The old path moves the pts to the reset's, so the
            // follow-up getDifference delivers everything newer than the answer again.
            let accountPastTheAnswer = installing == nil && keepsHigherStoredPts && ((transaction.getState() as? AuthorizedAccountState)?.state.map { $0.pts > pts } ?? false)
            // With the account past the answer a private chat's or basic group's top may be one that writer deleted
            // since: the recently-deleted record is per process (the notification extension's is not the app's), and the
            // newer pts means no difference delivers the deletion. Such a top is stored `.Random`, clearing nothing above
            // it, and its chat is anchored at its newest stored message below, so its next history fill confirms the top
            // (owner decision 2026-11-20, "Hole whole when past";
            // `testAnAccountResetPastTheAnswerLeavesAChatsTopForItsNextFillToConfirm`).
            var confirmedTops: [StoreMessage] = []
            var unconfirmedTops: [StoreMessage] = []
            for message in topMessages {
                if accountPastTheAnswer, case let .Id(id) = message.id, id.peerId.namespace == Namespaces.Peer.CloudUser || id.peerId.namespace == Namespaces.Peer.CloudGroup {
                    unconfirmedTops.append(message)
                } else {
                    confirmedTops.append(message)
                }
            }
            let _ = transaction.addMessages(confirmedTops, location: .UpperHistoryBlock)
            let _ = transaction.addMessages(unconfirmedTops, location: .Random)
            let topicTopMessages = fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedChats.topicTopMessages, logTag: "State", logPrefix: "account reset, topic tops"), since: fetched.fetchStartedAt, logTag: "State", logPrefix: "account reset, topic tops")
            let _ = transaction.addMessages(topicTopMessages, location: .Random)
            refreshStoredForumTopics(transaction: transaction, topics: fetchedChats.forumTopics, messages: topMessages + topicTopMessages)
            let _ = transaction.addMessages(fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: additionalMessages, logTag: "State", logPrefix: "account reset, reply targets"), since: fetched.fetchStartedAt, logTag: "State", logPrefix: "account reset, reply targets"), location: .Random)
            // The ghost tail (spec section 3 point 3, as amended 2026-10-24): every stored Cloud message above a
            // fetched dialog's top message, deleted as a received deletion without asking the server. Kept, such a
            // message would stay the chat's newest stored message and its chat-list preview. A dialog's
            // `top_message` is the chat's newest message when the server built the answer, so such a message was
            // deleted during the gap or is newer than the answer; a newer one (the account's own reply, sent while
            // this reset was in flight) has a pts above `pts`, so the follow-up getDifference delivers it again.
            // After both stores; before the read states are reset, so the server's read counts win over what the
            // deletions adjust.
            // A chat another writer moved past the answer while the reset ran keeps what is stored above its top:
            // such a message may be newer than the answer, delivered in order, and nothing would deliver it again
            // (with the next message in order above it, a hidden gap). A channel keeps them whatever its pts (owner
            // decision 2026-11-20): a post a history fill stored after the answer is above its top and still on the
            // server, and deleting it took it out of an open chat until the channel's difference brought it back. With
            // the channel's pts at or past the answer's nothing there is a ghost (its pts has seen every deletion up to
            // the answer); a channel whose pts the reset moves or first writes may keep a post deleted during the gap,
            // which its history's validation removes once a view shows it (`invalidatedPts`, set in the pts loop
            // below). They stay under the reset's hole: nothing clears above a top with a post kept above it. A
            // private chat or basic group keeps them when the account's stored pts is past the reset's
            // (`accountPastTheAnswer`): under the reset's hole, anchored at its newest stored message (below), for its
            // next history fill to confirm, since one deleted during the gap cannot be told from a newer one (as a
            // chat-list page leaves them).
            var ghostTail: [MessageId] = []
            var keptAboveTop = Set<PeerId>()
            var keptRegularIds: [MessageId] = []
            for id in storedCloudMessagesAboveTopMessages(transaction: transaction, fetchedChats: fetchedChats) {
                if id.peerId.namespace == Namespaces.Peer.CloudChannel {
                    keptAboveTop.insert(id.peerId)
                } else if accountPastTheAnswer && (id.peerId.namespace == Namespaces.Peer.CloudUser || id.peerId.namespace == Namespaces.Peer.CloudGroup) {
                    keptAboveTop.insert(id.peerId)
                    keptRegularIds.append(id)
                } else {
                    ghostTail.append(id)
                }
            }
            // One a writer past the answer delivered is newer than the answer; one deleted during the gap would stay the
            // chat's newest message and chat-list preview until the chat's next fill confirms it. They are asked about as
            // soon as this write commits (`confirmStoredMessages`, retried until answered), and one the server no longer
            // has goes as a received deletion, unless it was written again meanwhile (the versions read here; owner,
            // 2026-11-21: the minors fixed; `testAnAccountResetPastTheAnswerConfirmsTheMessagesKeptAboveATop`,
            // `testAnAccountResetPastTheAnswerKeepsAConfirmedMessageAboveATop`).
            if !keptRegularIds.isEmpty {
                var versions: [MessageId: UInt32] = [:]
                for id in keptRegularIds {
                    if let message = transaction.getMessage(id) {
                        versions[id] = message.stableVersion
                    }
                }
                let _ = keptToConfirm.swap((keptRegularIds, versions))
            }
            if !keptAboveTop.isEmpty {
                Logger.shared.log("State", "account reset: kept the stored messages above the tops of \(keptAboveTop.sorted()) (channels, and private chats or basic groups with the account's stored pts past the reset's)")
            }
            if !ghostTail.isEmpty {
                let deletedIds = deleteStoredMessagesAsReceivedDeletion(transaction: transaction, mediaBox: postbox.mediaBox, ids: ghostTail)
                Logger.shared.log("State", "account reset: deleted \(deletedIds.count) stored message(s) above the fetched top messages")
                // Its tops were stored while their tails still were, so `.UpperHistoryBlock` cleared no hole above them;
                // with nothing stored above a top now, the holes from it up go as its store would have removed them (a
                // top left under the reset's hole opened to a loading row and asked for its history again).
                if provedResets == nil {
                    clearHolesAboveStoredTops(transaction: transaction, peerIds: Set(ghostTail.map { $0.peerId }), topMessages: topMessages)
                }
            }
            // The proved writes' close of a confirming chat whose ghost tail went: the holes from its highest stored top up.
            provedResets?.apply(transaction: transaction, pass: \.tail)
            // A listed private chat's or basic group's anchor is its top (R4): everything below it is stored or under
            // the hole above, and in-order delivery from the reset's pts proves what comes after it. One that keeps
            // messages above its top is anchored at its newest stored message instead: everything is under the reset's
            // hole, and in-order delivery, from the newer pts, clears only above every message it keeps for its next
            // fill to confirm (without an anchor, a delivery below a kept message would anchor there and the next one
            // would clear the hole over it).
            // A dialog that lists no top (`top_message` 0) has no entry in `topMessageIds` but keeps everything it
            // stores, so the chats that keep messages are anchored by what they keep, not by their tops. With the account
            // past the answer every listed one is anchored so: its top, stored `.Random` above, waits under the reset's
            // hole for its next fill to confirm it.
            var anchoredAtNewest = keptAboveTop
            if accountPastTheAnswer {
                anchoredAtNewest.formUnion(fetchedChats.topMessageIds.keys)
            }
            // A chat's top as its ghost tail reads it: the pinned chats' answer, merged over the root page's, can carry an
            // older `top_message` than the root page's message (`testAnAccountResetPastTheAnswerAnchorsAtThePagesHighestTop`).
            let chatTops = fetchedChatTopMessageIds(fetchedChats)
            // Not past the answer, a chat's top is stored as a dialog's top (`.UpperHistoryBlock`), which cleared the reset's
            // hole above the highest one this write stored: the chat is anchored there, at the page's top only when it
            // stored none (every top deleted in flight, the hole intact). Anchored at a higher top deleted in flight, the ids
            // between them were neither stored nor under a hole
            // (`testAnAccountResetAnchorsAtTheTopItStoredWhenTheRootPagesHigherTopWasDeletedInFlight`,
            // `…WhenThePinnedAnswersHigherTopWasDeletedInFlight`).
            var storedTops: [PeerId: MessageId.Id] = [:]
            for message in topMessages {
                if case let .Id(id) = message.id, id.namespace == Namespaces.Message.Cloud {
                    storedTops[id.peerId] = max(storedTops[id.peerId] ?? id.id, id.id)
                }
            }
            for (peerId, topMessageId) in fetchedChats.topMessageIds where (peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup) && !anchoredAtNewest.contains(peerId) && provedResets == nil {
                setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .id(storedTops[peerId] ?? chatTops[peerId] ?? topMessageId.id))
            }
            // Never below the top: a top deleted while the answers were in flight is not stored (D2), and an anchor under it
            // would let in-order delivery clear the reset's hole over the ids between them
            // (`testAnAccountResetPastTheAnswerAnchorsNoLowerThanATopDeletedInFlight`).
            for peerId in anchoredAtNewest.sorted() where (peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup) && provedResets == nil {
                let newest = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud)?.id.id
                if let anchor = [newest, chatTops[peerId]].compactMap({ $0 }).max() {
                    setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .id(anchor))
                }
            }
            // The proved writes' anchors of the private chats and basic groups (a channel's comes with its pts below).
            if let provedResets {
                provedResets.apply(transaction: transaction, pass: \.anchor, peerIds: Set(provedResets.chats.keys.filter { $0.namespace == Namespaces.Peer.CloudUser || $0.namespace == Namespaces.Peer.CloudGroup }))
            }
            // A local read the server has not got yet is kept, and pushed (R-3).
            resetIncomingReadStatesKeepingLocalMarks(transaction: transaction, fetchedChats.readStates, context: "account reset")
            // The read state just written is the answer's, and so are the counters written below: a chat whose answer is
            // older than what is stored has its read state checked with the server again, and its counters left
            // unconfirmed below. A message kept above its chat's top was counted when it came and the answer leaves it out
            // (`keptAboveTop`, a channel on either path too: owner decisions 2026-11-20, "Re-check read state", "Keep
            // channels"; `testAnAccountResetPastTheAnswerRechecksTheReadStateOfAChatKeepingMessages`,
            // `testAnAccountResetRechecksTheReadStateOfAChannelKeepingAPostAboveItsTop`). A deletion or an outgoing read
            // another writer applied after the answer was built is not in it either: with the account past the reset's pts
            // every listed private chat and basic group, and every listed channel whose stored pts is past its answer's,
            // whatever it keeps (owner decision 2026-11-21, "Re-check those chats";
            // `testAnAccountResetPastTheAnswerRechecksEveryListedChat`, `testAnAccountResetRechecksAChannelPastItsAnswer`).
            // The channels' stored pts were read at the start of the write (`channelsPastTheirAnswer`), before the pts loop.
            // A push the line above queued for a local read the server has not got yet stays, with `thenSync` (either
            // path validates after it, the core path's commit queuing the validation; the kept state carries the local
            // count, which counted the kept message): Postbox
            // keeps one operation per chat, and a validation in its place held the push back until a validation found the
            // server behind (`testAnAccountResetsReadStateRecheckKeepsAQueuedPush`).
            var recheckedChats = keptAboveTop
            if accountPastTheAnswer {
                for peerId in Set(fetchedChats.readStates.keys).union(fetchedChats.topMessageIds.keys) where peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup {
                    recheckedChats.insert(peerId)
                }
            }
            recheckedChats.formUnion(channelsPastTheirAnswer)
            for peerId in recheckedChats.sorted() {
                if case .Push? = transaction.getIncomingReadStateSynchronizationOperation(peerId) {
                    transaction.setNeedsIncomingReadStatePush(peerId, thenSync: true)
                } else {
                    transaction.setNeedsIncomingReadStateSynchronization(peerId)
                }
            }
            
            for (peerId, autoremoveValue) in fetchedChats.ttlPeriods {
                transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
                    if peerId.namespace == Namespaces.Peer.CloudUser {
                        let current = (current as? CachedUserData) ?? CachedUserData()
                        return current.withUpdatedAutoremoveTimeout(autoremoveValue)
                    } else if peerId.namespace == Namespaces.Peer.CloudChannel {
                        let current = (current as? CachedChannelData) ?? CachedChannelData()
                        return current.withUpdatedAutoremoveTimeout(autoremoveValue)
                    } else if peerId.namespace == Namespaces.Peer.CloudGroup {
                        let current = (current as? CachedGroupData) ?? CachedGroupData()
                        return current.withUpdatedAutoremoveTimeout(autoremoveValue)
                    } else {
                        return current
                    }
                })
            }
            for (peerId, value) in fetchedChats.viewForumAsMessages {
                if value {
                    transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
                        if peerId.namespace == Namespaces.Peer.CloudChannel {
                            let current = (current as? CachedChannelData) ?? CachedChannelData()
                            return current.withUpdatedViewForumAsMessages(.known(value))
                        } else {
                            return current
                        }
                    })
                }
            }
            applyFetchedDialogSpamMarks(transaction: transaction, spamMarks: fetchedChats.spamMarks)
            
            for hole in transaction.allChatListHoles(groupId: .root) {
                transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
            }
            for hole in transaction.allChatListHoles(groupId: .group(1)) {
                transaction.replaceChatListHole(groupId: .group(1), index: hole.index, hole: nil)
            }
            
            if let hole = fetchedChats.lowerNonPinnedIndex.flatMap(ChatListHole.init) {
                transaction.addChatListHole(groupId: .root, hole: hole)
            }
            transaction.addChatListHole(groupId: .group(1), hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1)))
            
            // A listed chat is included with no pinning index when the answers carry the pinned chats: the root list's pins
            // are then set below from the server's list (or the merge, with a local change queued). Its stale pre-reset
            // index kept a pin the server had dropped, which `setPinnedItemIds` could not take off once the chat list's
            // entries were removed above (core flip seed 108, M7b; owner: "Fix on both paths (Recommended)").
            for peerId in fetchedChats.chatPeerIds {
                if let peer = transaction.getPeer(peerId) {
                    let pinningIndex: UInt16? = fetchedChats.pinnedItemIds == nil ? transaction.getPeerChatListIndex(peerId)?.1.pinningIndex : nil
                    transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: pinningIndex, minTimestamp: minTimestampForPeerInclusion(peer)))
                } else {
                    assertionFailure()
                }
            }
            
            for (peerId, peerGroupId) in fetchedChats.peerGroupIds {
                if let peer = transaction.getPeer(peerId) {
                    transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: peerGroupId, pinningIndex: nil, minTimestamp: minTimestampForPeerInclusion(peer)))
                } else {
                    assertionFailure()
                }
            }
            
            var movedChannels = Set<PeerId>()
            // The listed channels whose stored pts is at or below the answer's: what lies above their tops is newer
            // than the answer, and their difference delivers it in order.
            var channelsAtTheAnswer = Set<PeerId>()
            for (peerId, channelPts) in fetchedChats.channelStates {
                if let current = transaction.getPeerChatState(peerId) as? ChannelState {
                    if current.pts > channelPts {
                        // Another writer committed past the page's pts while the reset ran (the core path's channel
                        // machine, decision 3; the old path's channel polls or the notification extension): its state is
                        // the newer one, never lowered (the no-hidden-gap design's R4), and its anchor stays with it.
                        continue
                    }
                    channelsAtTheAnswer.insert(peerId)
                    if current.pts != channelPts {
                        movedChannels.insert(peerId)
                        // The account reset skips the channel's own difference, so what is stored below the new
                        // pts is unverified: raising invalidatedPts makes the channel's history validation check
                        // it when the history is next shown. It never lowers it: an older page's lower pts would
                        // stop the revalidation of what the higher one marks. A channel whose pts did not move is
                        // left alone.
                        transaction.setPeerChatState(peerId, state: current.withUpdatedPts(channelPts).withUpdatedInvalidatedPts(max(current.invalidatedPts ?? channelPts, channelPts)))
                        // Its pts moved: a pts jump is a reset (R4), the dialog's top its anchor and every space below
                        // it holed down to the old anchor (a channel out of the chat list got no hole above).
                        if let provedResets, provedResets.chats[peerId] != nil {
                            provedResets.apply(transaction: transaction, pass: \.anchor, peerIds: [peerId])
                        } else {
                            setHistoryAnchorForPtsJump(transaction: transaction, peerId: peerId, topMessageId: fetchedChats.topMessageIds[peerId]?.id)
                        }
                    }
                } else {
                    movedChannels.insert(peerId)
                    channelsAtTheAnswer.insert(peerId)
                    // The dialog's top is the channel's anchor: every message above it is newer than the dialog's pts
                    // (F-1). What it stored before this write is unverified, as a moved channel's: kept above its top or
                    // below it, a post may have been deleted while the channel had no state. One that stored nothing (a
                    // first launch's every channel) holds only what this answer brought.
                    let invalidatedPts: Int32? = statelessChannelsStoringMessages.contains(peerId) ? channelPts : nil
                    transaction.setPeerChatState(peerId, state: ChannelState(pts: channelPts, invalidatedPts: invalidatedPts, synchronizedUntilMessageId: fetchedChats.topMessageIds[peerId]?.id))
                    if let provedResets, provedResets.chats[peerId] != nil {
                        provedResets.apply(transaction: transaction, pass: \.anchor, peerIds: [peerId])
                    } else {
                        setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: fetchedChats.topMessageIds[peerId].map { .id($0.id) } ?? .none)
                    }
                }
            }
            wroteChannels?(movedChannels)
            // A channel keeps its anchor through the reset, so a top at or below it (a quiet channel's: its newest post
            // its anchor; one whose newest posts were deleted) clears no hole above it when stored and stayed under the
            // reset's hole: the channel opened to a loading row and asked for its history again. With the channel's pts
            // at or below the answer's, what lies above its top is newer than the answer and its difference delivers it
            // in order, so the holes from it up go as for a top above the anchor
            // (`testAnAccountResetLeavesAQuietChannelsTopOutOfItsHole`). Nothing here clears above the top of a
            // channel another writer moved past the answer, nor above a top with a post kept above it (the clear needs
            // the top to be the newest stored message). An anchor above the top comes down to it with the clear
            // (`testAnAccountResetLeavesAChannelsTopBelowItsAnchorOutOfItsHole`): what lies between them may be owed.
            if let provedResets {
                provedResets.apply(transaction: transaction, pass: \.close, peerIds: channelsAtTheAnswer)
            } else {
                clearHolesAboveStoredTops(transaction: transaction, peerIds: channelsAtTheAnswer, topMessages: topMessages)
            }
            
            if let replacePinnedItemIds = fetchedChats.pinnedItemIds {
                // A queued local pinned change is kept, its base moved to this list (M6b, "keep local, re-base"). The
                // local list is the one read before the exclusion, less every chat the archive's page holds: a queued
                // pin of a chat archived elsewhere is dropped, the later archive wins (an archived chat is not pinned in
                // the root list; core flip seed 178, owner: "Reset sees the archive (Recommended)").
                let localPinnedItemIds = localRootPinnedItemIds.filter { item in
                    switch item {
                    case let .peer(peerId):
                        if let groupId = fetchedChats.peerGroupIds[peerId], groupId != .root {
                            return false
                        }
                        return true
                    }
                }
                setServerPinnedItemIds(transaction: transaction, groupId: .root, server: replacePinnedItemIds.map(PinnedItemId.peer), local: localPinnedItemIds, since: fetched.pinnedWriteMark)
            }
            
            for (peerId, summary) in fetchedChats.mentionTagSummaries {
                writeServerMessageCounter(transaction: transaction, peerId: peerId, threadId: nil, counterKind: .mention, topMessageId: summary.range.maxId, count: summary.count, kind: .reset)
            }
            for (peerId, summary) in fetchedChats.reactionTagSummaries {
                writeServerMessageCounter(transaction: transaction, peerId: peerId, threadId: nil, counterKind: .reaction, topMessageId: summary.range.maxId, count: summary.count, kind: .reset)
            }
            for (peerId, summary) in fetchedChats.pollVoteTagSummaries {
                writeServerMessageCounter(transaction: transaction, peerId: peerId, threadId: nil, counterKind: .pollVote, topMessageId: summary.range.maxId, count: summary.count, kind: .reset)
            }
            // The keys the reset did not write (a chat beyond its page, a topic its dialogs do not carry) may have missed
            // the skipped gap's updates: unconfirmed, each is asked when it comes on screen.
            var writtenCounterKeys = Set<MessageCounterKey>()
            for (peerId, _) in fetchedChats.mentionTagSummaries {
                writtenCounterKeys.insert(MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention))
            }
            for (peerId, _) in fetchedChats.reactionTagSummaries {
                writtenCounterKeys.insert(MessageCounterKey(peerId: peerId, threadId: nil, kind: .reaction))
            }
            for (peerId, _) in fetchedChats.pollVoteTagSummaries {
                writtenCounterKeys.insert(MessageCounterKey(peerId: peerId, threadId: nil, kind: .pollVote))
            }
            for (threadMessageId, _) in fetchedChats.threadInfos {
                for kind in MessageCounterKind.all {
                    writtenCounterKeys.insert(MessageCounterKey(peerId: threadMessageId.peerId, threadId: threadMessageId.threadId, kind: kind))
                }
            }
            // A chat whose answer is older than the store (`recheckedChats` above): the answer's counts may leave out
            // what is stored since.
            writtenCounterKeys = writtenCounterKeys.filter { !recheckedChats.contains($0.peerId) }
            transaction.unconfirmMessageCounters(except: writtenCounterKeys)
            // Their keys are forgotten too (one hole up to everything the chat stores, the count kept, unconfirmed): a
            // message kept above the answer's top was left a known non-member of the key the answer's write made, so a
            // re-ask that counts it and a later read of it could leave the key wrong while confirmed (owner, 2026-11-23;
            // `testAnAccountResetForgetsTheCounterKeysOfAChatKeepingAMessageAboveItsTop`,
            // `testAnAccountResetForgetsTheCounterKeysOfAChannelKeepingAPostAboveItsTop`).
            for peerId in recheckedChats.sorted() {
                for key in transaction.getMessageCounterKeys(peerId: peerId) {
                    forgetMessageCounter(transaction: transaction, key: key, reason: .answerBehindTheStore)
                }
            }
            
            for (groupId, summary) in fetchedChats.folderSummaries {
                transaction.resetPeerGroupSummary(groupId: groupId, namespace: Namespaces.Message.Cloud, summary: summary)
            }
            
            let savedMessageTags = transaction.getMessageTagSummaryCustomTags(peerId: accountPeerId, threadId: nil, tagMask: [], namespace: Namespaces.Message.Cloud)
            if !savedMessageTags.isEmpty {
                for tag in savedMessageTags {
                    transaction.replaceMessageTagSummary(peerId: accountPeerId, threadId: nil, tagMask: [], namespace: Namespaces.Message.Cloud, customTag: tag, count: 0, maxId: 1)
                }
                transaction.invalidateMessageHistoryTagsSummary(peerId: accountPeerId, threadId: nil, namespace: Namespaces.Message.Cloud, tagMask: [], customTag: savedMessageTags[0])
            }
            
            transaction.reindexUnreadCounters()
            
            if let installing, let currentState = transaction.getState() as? AuthorizedAccountState {
                // A first launch: getState's whole state, in the transaction that wrote the first page.
                Logger.shared.log("State", "first-launch reset: installing pts \(installing.pts), qts \(installing.qts), date \(installing.date), seq \(installing.seq)")
                transaction.setState(currentState.changedState(installing))
                if let folders = fetched.folders {
                    // The batch's folders, so the folder tabs show with the page (the owner, 2026-11-10).
                    storeFirstLaunchFolders(transaction: transaction, folders)
                }
            } else if keepsHigherStoredPts, let currentInnerState = (transaction.getState() as? AuthorizedAccountState)?.state, currentInnerState.pts > pts {
                Logger.shared.log("State", "account reset: the stored pts \(currentInnerState.pts) is past the reset's \(pts) (another writer moved it), keeping it")
            } else if let currentState = transaction.getState() as? AuthorizedAccountState, let currentInnerState = currentState.state {
                // The pts differenceTooLong carried is the state to continue from (the constructor's own
                // definition; tdlib and Android do the same). qts, date and seq stay, so the next getDifference
                // fetches the gap's secret-chat messages and dated updates, which updates.getState skipped (G10).
                Logger.shared.log("State", "account reset: pts \(currentInnerState.pts) -> \(pts), keeping qts \(currentInnerState.qts), date \(currentInnerState.date), seq \(currentInnerState.seq)")
                transaction.setState(currentState.changedState(AuthorizedAccountState.State(pts: pts, qts: currentInnerState.qts, date: currentInnerState.date, seq: currentInnerState.seq)))
            }
            for (peerId, threadIds) in pendingThreadIds {
                addPendingForumThreadInfos(transaction: transaction, peerId: peerId, threadIds: threadIds)
            }
            return true
        })
        |> mapToSignal { written -> Signal<Never, NoError> in
            if written {
                let kept = keptToConfirm.with { $0 }
                if !kept.ids.isEmpty {
                    // Not awaited: the reset's caller polls again at once, while the confirmation retries until answered (a
                    // definite error retried for ever must not hold the poll back).
                    Logger.shared.log("State", "account reset: asking about \(kept.ids.count) message(s) kept above the tops of chats past the answer")
                    let confirmation = (confirmStoredMessages(accountPeerId: accountPeerId, postbox: postbox, source: .network(network), ids: kept.ids)
                    |> mapToSignal { confirmation -> Signal<Void, NoError> in
                        return postbox.transaction { transaction -> Void in
                            let deletedIds = applyStoredMessageConfirmation(transaction: transaction, accountPeerId: accountPeerId, mediaBox: postbox.mediaBox, confirmation: confirmation, versions: kept.versions)
                            if !deletedIds.isEmpty {
                                Logger.shared.log("State", "account reset: deleted \(deletedIds.count) kept message(s) the server no longer has")
                            }
                        }
                    }).start()
                    // Held by the account's state manager (`followUps`), so it ends with the account: a request retried
                    // until answered would otherwise hold the Postbox after a logout
                    // (`testAnAccountResetsConfirmationOfKeptMessagesEndsWithTheAccount`).
                    followUps?.add(confirmation)
                }
                return .complete()
            }
            if prefetched {
                // The batch's answers are too old to store: the core reads that nothing was written and sends the batch
                // again after its backoff (M8b).
                Logger.shared.log("State", "first-launch reset: the batch's answers are too old to store; writing nothing, the batch is sent again")
                return .complete()
            }
            let restarts = staleRestarts + 1
            let restartDelay = FetchedAnswerAge.staleRestartDelay(restarts)
            Logger.shared.log("State", "account reset: restart \(restarts) in a row after answers too old to store, waiting \(restartDelay) s first")
            let restart = _internal_resetAccountState(postbox: postbox, network: network, accountPeerId: accountPeerId, pts: pts, staleRestarts: restarts, keepsHigherStoredPts: keepsHigherStoredPts, installing: installing, requiresInnerState: requiresInnerState, wroteChannels: wroteChannels, registerReferences: registerReferences, followUps: followUps)
            if restartDelay > 0.0 {
                // Inside this reset's subscription, so whoever holds it (the manager's `accountResetDisposable`)
                // still cancels the wait.
                return restart |> delay(restartDelay, queue: Queue.concurrentDefaultQueue())
            }
            return restart
        }
    }
}

/// Each chat's part of the account reset as the proved writes decide it (`writeResetChat`), read before the reset's first
/// write: every chat-list chat and every chat the answer lists (private chats, basic groups, channels), its view (anchor,
/// newest stored id, the ids stored above its dialog's top) and how the answer meets it, as the Swift passes read it:
/// a confirming chat listed (its top the page's, `fetchedChatTopMessageIds`, 0 for none; its tops those the reset stores,
/// without one deleted in flight) or not; a channel by its stored pts against its answer's, read before the pts loop
/// writes any.
private func provedAccountResetChats(transaction: Transaction, fetchedChats: FetchedChatList, chatListPeerIds: [PeerId], accountPastTheAnswer: Bool, statelessChannelsStoringMessages: Set<PeerId>) -> ProvedResetChats {
    let listed = Set(fetchedChats.chatPeerIds).union(fetchedChats.peerGroupIds.keys).union(fetchedChats.topMessageIds.keys)
    var tops: [PeerId: [MessageId.Id]] = [:]
    for message in fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedChats.storeMessages, logTag: "State", logPrefix: "account reset, the proved writes' tops") {
        if case let .Id(id) = message.id, id.namespace == Namespaces.Message.Cloud {
            tops[id.peerId, default: []].append(id.id)
        }
    }
    var above: [PeerId: [MessageId.Id]] = [:]
    for id in storedCloudMessagesAboveTopMessages(transaction: transaction, fetchedChats: fetchedChats) {
        above[id.peerId, default: []].append(id.id)
    }
    let chatTops = fetchedChatTopMessageIds(fetchedChats)
    func ids(_ list: [MessageId.Id]?) -> [UInt64] {
        return (list ?? []).map { UInt64(max(0, $0)) }
    }
    var views: [PeerId: SyncCoreWritesResetView] = [:]
    var args: [PeerId: SyncCoreWritesResetArgs] = [:]
    for peerId in Set(chatListPeerIds).union(listed) {
        let confirms = peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup
        guard confirms || peerId.namespace == Namespaces.Peer.CloudChannel else {
            continue
        }
        let isListed = listed.contains(peerId)
        views[peerId] = provedResetView(transaction: transaction, peerId: peerId, above: isListed ? (above[peerId] ?? []) : [])
        if confirms {
            args[peerId] = isListed ? .chat(top: UInt64(max(0, chatTops[peerId] ?? 0)), tops: ids(tops[peerId]), past: accountPastTheAnswer) : .unlisted(confirms: true)
        } else if let channelPts = fetchedChats.channelStates[peerId] {
            let top = fetchedChats.topMessageIds[peerId].map { UInt64(max(0, $0.id)) }
            if let current = transaction.getPeerChatState(peerId) as? ChannelState {
                if current.pts > channelPts {
                    args[peerId] = .channelPast(top: top ?? 0, tops: ids(tops[peerId]))
                } else if current.pts == channelPts {
                    args[peerId] = .channelAt(top: top ?? 0, tops: ids(tops[peerId]))
                } else if let top {
                    args[peerId] = .channelMoved(top: top, tops: ids(tops[peerId]), fresh: false, storedAny: false)
                } else {
                    args[peerId] = .channelNoTop
                }
            } else if let top {
                args[peerId] = .channelMoved(top: top, tops: ids(tops[peerId]), fresh: true, storedAny: statelessChannelsStoringMessages.contains(peerId))
            } else {
                args[peerId] = .channelNoTop
            }
        } else {
            args[peerId] = .unlisted(confirms: false)
        }
    }
    return ProvedResetChats(views: views, args: args)
}

/// The holes of the main history and its tags from each chat's stored top up, in `peerIds`, when nothing of the chat is
/// stored above its top (as `.UpperHistoryBlock` removes them when it stores a top). A top left out of the store (deleted
/// while the answer was in flight) keeps its hole. An anchor above the top comes down to it: the ids between them, no
/// longer under a hole, may be owed (a channel at its answer whose anchor a later dialog's top set, that top deleted
/// here since), and a store at or below the anchor holes nothing below itself
/// (`testAnAccountResetAtTheAnswerLeavesNoOwedPostBelowAnAnchorAboveItsTopUnheld`).
private func clearHolesAboveStoredTops(transaction: Transaction, peerIds: Set<PeerId>, topMessages: [StoreMessage]) {
    var tops: [PeerId: MessageId.Id] = [:]
    for message in topMessages {
        if case let .Id(id) = message.id, id.namespace == Namespaces.Message.Cloud, peerIds.contains(id.peerId) {
            tops[id.peerId] = max(tops[id.peerId] ?? id.id, id.id)
        }
    }
    for (peerId, top) in tops.sorted(by: { $0.key < $1.key }) {
        guard let newest = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud)?.id, newest.id == top else {
            continue
        }
        transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: top ... (Int32.max - 1))
        if let anchor = historyAnchorId(transaction: transaction, peerId: peerId), anchor > top {
            setHistoryAnchor(transaction: transaction, peerId: peerId, anchor: .id(top))
        }
    }
}
