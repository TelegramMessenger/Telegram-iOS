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
/// answers, deletes the ghost tail (every stored message above a fetched dialog's top message) and moves the
/// stored pts to `pts`, the one differenceTooLong carried. qts, date and seq stay, so the caller's next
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
/// past `pts` while the reset was in flight, instead of lowering it (D-e), and likewise a channel's stored pts above its
/// dialog's (the channel machine's commits; decision 3: no channel pts is lowered); `wroteChannels` is told, inside the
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
func _internal_resetAccountState(postbox: Postbox, network: Network, accountPeerId: PeerId, pts: Int32, staleRestarts: Int = 0, keepsHigherStoredPts: Bool = false, installing: AuthorizedAccountState.State? = nil, requiresInnerState: Bool = false, prefetched: (chats: FetchedChatList, fetchStartedAt: Double, pinnedWriteMark: Int64, folders: FirstLaunchFolders?)? = nil, wroteChannels: ((Set<PeerId>) -> Void)? = nil, registerReferences: ((Transaction, [StoreMessage]) -> Void)? = nil) -> Signal<Never, NoError> {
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
        return writeAccountReset(postbox: postbox, network: network, accountPeerId: accountPeerId, pts: pts, staleRestarts: staleRestarts, keepsHigherStoredPts: keepsHigherStoredPts, installing: installing, requiresInnerState: requiresInnerState, prefetched: prefetched != nil, fetched: fetched, wroteChannels: wroteChannels, registerReferences: registerReferences)
    }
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
private func writeAccountReset(postbox: Postbox, network: Network, accountPeerId: PeerId, pts: Int32, staleRestarts: Int, keepsHigherStoredPts: Bool, installing: AuthorizedAccountState.State?, requiresInnerState: Bool, prefetched: Bool, fetched: FetchedAccountReset, wroteChannels: ((Set<PeerId>) -> Void)?, registerReferences: ((Transaction, [StoreMessage]) -> Void)?) -> Signal<Never, NoError> {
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
        let register: ((Transaction, [StoreMessage]) -> Void)? = registerReferences.map { registerReferences in
            return { transaction, messages in
                if !writesNothing.with({ $0 }) {
                    registerReferences(transaction, messages)
                }
            }
        }
        return withResolvedAssociatedMessagesOrStoringFirst(storesFirst: registerReferences != nil, register: register, postbox: postbox, source: .network(network), accountPeerId: accountPeerId, parsedPeers: fetchedChats.peers, storeMessages: fetchedChats.storeMessages, resolveThreads: false, { transaction, additionalPeers, additionalMessages -> Bool in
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
            for peerId in transaction.chatListGetAllPeerIds() {
                if peerId.namespace != Namespaces.Peer.SecretChat {
                    transaction.updatePeerChatListInclusion(peerId, inclusion: .notIncluded)
                }
                
                if peerId.namespace != Namespaces.Peer.SecretChat {
                    transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
                }
                
                if peerId.namespace == Namespaces.Peer.CloudChannel {
                    if let channel = transaction.getPeer(peerId) as? TelegramChannel, channel.isForumOrMonoForum {
                        transaction.setPeerPinnedThreads(peerId: peerId, threadIds: [])
                        for threadId in transaction.setMessageHistoryThreads(peerId: peerId) {
                            if let data = storedMessageHistoryThreadData(transaction: transaction, peerId: peerId, threadId: threadId) {
                                storedThreadData[PeerAndBoundThreadId(peerId: peerId, threadId: threadId)] = data
                            }
                            transaction.setMessageHistoryThreadInfo(peerId: peerId, threadId: threadId, info: nil)
                            transaction.addHole(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
                        }
                    }
                    transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, _ in nil })
                    transaction.setPeerThreadCombinedState(peerId: peerId, state: nil)
                }
            }
            
            transaction.removeAllChatListEntries(groupId: .root, exceptPeerNamespace: Namespaces.Peer.SecretChat)
            transaction.removeAllChatListEntries(groupId: .group(1), exceptPeerNamespace: Namespaces.Peer.SecretChat)
            
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: fetchedChats.peers.union(with: additionalPeers))
            _internal_applyFetchedChatInputStates(transaction: transaction, accountPeerId: accountPeerId, inputStates: fetchedChats.inputStates)
            for (thread, draft) in fetchedChats.threadInputStates {
                _internal_applyFetchedDialogDraft(transaction: transaction, accountPeerId: accountPeerId, peerId: thread.peerId, threadId: thread.threadId, draft: draft)
            }

            for (threadMessageId, data) in fetchedChats.threadInfos {
                if let entry = StoredMessageHistoryThreadInfo(messageHistoryThreadDataKeepingLocalRead(stored: storedThreadData[threadMessageId], server: data.data)) {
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
            // forum's can bring its topics' top messages too (`resolveForumThreads`); `.UpperHistoryBlock` removes the
            // hole above the lowest message it stores for a chat.
            // One edited while the answers were in flight is stored as its edit (owner decision 2026-10-25).
            let topMessages = fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: fetchedChats.storeMessages, logTag: "State", logPrefix: "account reset, top messages"), since: fetched.fetchStartedAt, logTag: "State", logPrefix: "account reset, top messages")
            let _ = transaction.addMessages(topMessages, location: .UpperHistoryBlock)
            refreshStoredForumTopics(transaction: transaction, topics: fetchedChats.forumTopics, messages: topMessages)
            let _ = transaction.addMessages(fetchedMessagesWithRecentEdits(transaction: transaction, messages: fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: additionalMessages, logTag: "State", logPrefix: "account reset, reply targets"), since: fetched.fetchStartedAt, logTag: "State", logPrefix: "account reset, reply targets"), location: .Random)
            // The ghost tail (spec section 3 point 3, as amended 2026-10-24): every stored Cloud message above a
            // fetched dialog's top message, deleted as a received deletion without asking the server. The top messages
            // were just stored with `.UpperHistoryBlock`, which removes the hole from them upward, so such a message
            // would otherwise be shown at once as the chat's newest and become its chat-list preview. A dialog's
            // `top_message` is the chat's newest message when the server built the answer, so such a message was
            // deleted during the gap or is newer than the answer; a newer one (the account's own reply, sent while
            // this reset was in flight) has a pts above `pts`, so the follow-up getDifference delivers it again.
            // After both stores; before the read states are reset, so the server's read counts win over what the
            // deletions adjust.
            let ghostTail = storedCloudMessagesAboveTopMessages(transaction: transaction, fetchedChats: fetchedChats)
            if !ghostTail.isEmpty {
                let deletedIds = deleteStoredMessagesAsReceivedDeletion(transaction: transaction, mediaBox: postbox.mediaBox, ids: ghostTail)
                Logger.shared.log("State", "account reset: deleted \(deletedIds.count) stored message(s) above the fetched top messages")
            }
            // A local read the server has not got yet is kept, and pushed (R-3).
            resetIncomingReadStatesKeepingLocalMarks(transaction: transaction, fetchedChats.readStates, context: "account reset")
            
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
            for (peerId, channelPts) in fetchedChats.channelStates {
                if let current = transaction.getPeerChatState(peerId) as? ChannelState {
                    if keepsHigherStoredPts && current.pts > channelPts {
                        // The core path: the channel machine committed past the page's pts while the reset ran; its
                        // state is the newer one, never lowered (decision 3).
                        continue
                    }
                    if current.pts != channelPts {
                        movedChannels.insert(peerId)
                        // The account reset skips the channel's own difference, so what is stored below the new
                        // pts is unverified: raising invalidatedPts makes the channel's history validation check
                        // it when the history is next shown. It never lowers it: an older page's lower pts would
                        // stop the revalidation of what the higher one marks. A channel whose pts did not move is
                        // left alone.
                        transaction.setPeerChatState(peerId, state: current.withUpdatedPts(channelPts).withUpdatedInvalidatedPts(max(current.invalidatedPts ?? channelPts, channelPts)))
                    }
                } else {
                    movedChannels.insert(peerId)
                    // The dialog's top is the channel's anchor: every message above it is newer than the dialog's pts
                    // (F-1).
                    transaction.setPeerChatState(peerId, state: ChannelState(pts: channelPts, invalidatedPts: nil, synchronizedUntilMessageId: fetchedChats.topMessageIds[peerId]?.id))
                }
            }
            wroteChannels?(movedChannels)
            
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
            transaction.unconfirmMessageCounters(except: writtenCounterKeys)
            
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
            let restart = _internal_resetAccountState(postbox: postbox, network: network, accountPeerId: accountPeerId, pts: pts, staleRestarts: restarts, keepsHigherStoredPts: keepsHigherStoredPts, installing: installing, requiresInnerState: requiresInnerState, wroteChannels: wroteChannels, registerReferences: registerReferences)
            if restartDelay > 0.0 {
                // Inside this reset's subscription, so whoever holds it (the manager's `accountResetDisposable`)
                // still cancels the wait.
                return restart |> delay(restartDelay, queue: Queue.concurrentDefaultQueue())
            }
            return restart
        }
    }
}
