import Foundation
import Postbox
internal import TelegramApi

/// How many stored messages one confirmation round of a history fill checks (spec 2026-10-15 §4,
/// docs/superpowers/specs/2026-10-15-difference-too-long-design.md).
let historyFillConfirmationLimit = 200

/// Whether a history fill reconciles the range it closes (spec §4): a fill of a private chat or a basic
/// group, in the Cloud namespace, of the chat's own history or of a thread of it (a Saved Messages sublist, a
/// bot forum's topic; since 2026-12-14: a thread's fill that did not confirm showed a message deleted during an
/// account reset's gap, C4b.1's P4c). Channels keep their own validation; live locations and custom tags close
/// on the server's word alone.
func historyFillReconciles(peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace) -> Bool {
    guard case let .direct(peerId, _) = peerInput else {
        return false
    }
    if namespace != Namespaces.Message.Cloud {
        return false
    }
    if peerId.namespace != Namespaces.Peer.CloudUser && peerId.namespace != Namespaces.Peer.CloudGroup {
        return false
    }
    switch space {
    case .everywhere:
        return true
    case let .tag(tag):
        // A live-location answer (messages.getRecentLocations) proves nothing about a range.
        return tag != .liveLocation
    case .customTag:
        return false
    }
}

/// The stored messages one confirmation round of a history fill checks, and the part of the filled
/// range the fill closes once they are confirmed.
struct HistoryFillConfirmationPlan: Equatable {
    /// At most `limit` candidates: the ones nearest the edge the fill started from.
    var batch: [MessageId]
    /// `filledRange` when every candidate is in `batch`. Otherwise `filledRange` cut just before the
    /// nearest candidate left over on each side of the edge, so no unconfirmed message is revealed; the
    /// fill makes the rest a hole for the next fill, also where it was none (Holes.swift). It always holds the edge (the start of a `.range`, the anchor
    /// of an `.aroundId`), so the view's next hole is a new, smaller one, never the one just filled.
    var closedRange: ClosedRange<MessageId.Id>
}

/// Orders `candidates` by distance from the edge the fill started from (nearer first, the lower id on a
/// tie) and plans one round of at most `limit` of them. A downward `.range` starts at
/// `filledRange.upperBound`, an upward one at `filledRange.lowerBound`, an `.aroundId` at its anchor.
/// `candidates` must lie in `filledRange`.
func historyFillConfirmationPlan(candidates: [MessageId], direction: MessageHistoryViewRelativeHoleDirection, filledRange: ClosedRange<MessageId.Id>, limit: Int) -> HistoryFillConfirmationPlan {
    let edge: MessageId.Id
    switch direction {
    case let .range(start, end):
        edge = start.id <= end.id ? filledRange.lowerBound : filledRange.upperBound
    case let .aroundId(anchor):
        edge = anchor.id
    }
    let ordered = candidates.sorted(by: { lhs, rhs in
        let lhsDistance = abs(Int64(lhs.id) - Int64(edge))
        let rhsDistance = abs(Int64(rhs.id) - Int64(edge))
        if lhsDistance != rhsDistance {
            return lhsDistance < rhsDistance
        }
        return lhs.id < rhs.id
    })
    let batchCount = max(1, limit)
    var lowerBound = filledRange.lowerBound
    var upperBound = filledRange.upperBound
    for id in ordered.dropFirst(batchCount) {
        if id.id < edge {
            lowerBound = max(lowerBound, id.id + 1)
        } else {
            upperBound = min(upperBound, id.id - 1)
        }
    }
    // The nearest candidate is always in the batch, so a left-over one is never the edge itself and,
    // with every candidate inside `filledRange`, the bounds cannot cross.
    assert(lowerBound <= upperBound)
    return HistoryFillConfirmationPlan(batch: Array(ordered.prefix(batchCount)), closedRange: lowerBound ... max(lowerBound, upperBound))
}

/// The stored ids of `filledRange` nearest the edge a fill started from: at most `limit` from the edge's
/// side of a `.range`, at most `limit` on each side of an `.aroundId` anchor. Those are all
/// `historyFillConfirmationPlan` needs: the round's candidates and the nearest one left over on each side.
///
/// Without `tag`, every stored message, by id (`messageIdsInRange`, so an imported message with a new id
/// and an old date is where its id puts it). With `tag`, only the messages carrying it, from the tag's own
/// index inside the range (`messageIndicesWithTag`), however many newer messages carry the tag. That index
/// is ordered by date, so there "nearest" is by date, and a message of the range dated before the stored
/// message just below it or after the one just above it is not read, whichever side was imported; only when
/// those two neighbours cross is the tag's whole index read. A message missed so is not a candidate: it is
/// left unconfirmed and stays stored, as before reconciliation; it is never deleted. With `threadId`, the thread's
/// own index (with `tag`, the thread's index for the tag), read as a tag's (`messageIndicesInThread`).
func historyFillStoredIdsNearEdge(transaction: Transaction, peerId: PeerId, threadId: Int64?, namespace: MessageId.Namespace, tag: MessageTags?, direction: MessageHistoryViewRelativeHoleDirection, filledRange: ClosedRange<MessageId.Id>, limit: Int) -> [MessageId] {
    func read(_ range: ClosedRange<MessageId.Id>, fromUpperBound: Bool) -> [MessageId] {
        if let threadId {
            return transaction.messageIndicesInThread(peerId: peerId, threadId: threadId, namespace: namespace, tag: tag, range: range, limit: limit, fromUpperBound: fromUpperBound).map { $0.id }
        } else if let tag = tag {
            return transaction.messageIndicesWithTag(peerId: peerId, namespace: namespace, tag: tag, range: range, limit: limit, fromUpperBound: fromUpperBound).map { $0.id }
        } else {
            return transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: range, limit: limit, fromUpperBound: fromUpperBound)
        }
    }
    switch direction {
    case let .range(start, end):
        // A downward fill starts at the top of the range, an upward one at its bottom.
        return read(filledRange, fromUpperBound: start.id > end.id)
    case let .aroundId(anchor):
        var result: [MessageId] = []
        if anchor.id >= filledRange.lowerBound {
            result.append(contentsOf: read(filledRange.lowerBound ... min(anchor.id, filledRange.upperBound), fromUpperBound: true))
        }
        if anchor.id < filledRange.upperBound {
            result.append(contentsOf: read(max(anchor.id + 1, filledRange.lowerBound) ... filledRange.upperBound, fromUpperBound: false))
        }
        return result
    }
}

/// What a history fill confirms before it writes anything.
struct HistoryFillReconciliation {
    var plan: HistoryFillConfirmationPlan
    /// `stableVersion` of each batch candidate when it was read. `applyStoredMessageConfirmation` leaves
    /// alone a candidate written since (an edit or a deletion that arrived meanwhile): the newer write wins.
    var versions: [MessageId: UInt32]
    /// `stableVersion` of each answer message that was already stored when the answer was parsed. The
    /// answer is stored only once the confirmation answers, so it can be older than a deletion or an edit
    /// that arrived meanwhile; `historyFillAnswerToStore` leaves such a message as that write left it.
    var answerVersions: [MessageId: UInt32]
}

/// The answer messages a fill that waited for a confirmation stores: all of them except those stored when
/// the answer was parsed (`answerVersions`) and deleted or written again since. Those writes arrived while
/// the confirmation was in flight and are newer than the answer, so they win, as a candidate's do.
func historyFillAnswerToStore(transaction: Transaction, storeMessages: [StoreMessage], answerVersions: [MessageId: UInt32]) -> [StoreMessage] {
    return storeMessages.filter { message in
        guard case let .Id(id) = message.id, let version = answerVersions[id] else {
            return true
        }
        guard let current = transaction.getMessage(id) else {
            return false
        }
        return current.stableVersion == version
    }
}

/// `messages` without those deleted in the last few minutes (`Transaction.wasMessageDeletedRecently`; owner
/// decision D2, 2026-10-15). An answer to a request that was in flight while such a deletion landed can predate
/// it: storing one of its messages would bring a deleted message back. This covers a message never stored here
/// too (an update deleting a message the fetch was bringing), which a fill's `answerVersions` cannot see. Every
/// history fill applies it to its answer and to the reply targets its follow-up fetches, with or without a
/// confirmation; the account reset, the chat-list hole fill and a channel reset apply it to the dialogs' top messages
/// and their reply targets. A skip is logged under `logTag` as `logPrefix: not storing [...]`.
///
/// Nor those of a deletion still queued (`OperationLogTags.CloudChatRemoveMessages`: a removal's ids, a whole-chat
/// clear's ids up to its top; the owner's ruling on M6b's P3): the record of recent deletions is per process, so after
/// a relaunch a deletion not yet on the server is only in its entry, and storing the message again would leave it
/// behind once the deletion's answer moves the pts over it. A definite refusal drops the entry, and a later fetch
/// stores the message then.
///
/// `keepingStored` (the history validation's; the owner's ruling on M6b's P5) keeps a message that is stored: the rule
/// keeps a deleted message from coming back, and one already back must still take the validation's answer, or it stays
/// below `invalidatedPts` and the view validates it for ever.
func fetchedMessagesWithoutRecentDeletions(transaction: Transaction, messages: [StoreMessage], logTag: String, logPrefix: String, keepingStored: Bool = false) -> [StoreMessage] {
    var result: [StoreMessage] = []
    var skipped: [MessageId] = []
    var queuedDeletions: [PeerId: QueuedCloudDeletions] = [:]
    for message in messages {
        guard case let .Id(id) = message.id else {
            result.append(message)
            continue
        }
        if keepingStored && transaction.getMessage(id) != nil {
            result.append(message)
            continue
        }
        if transaction.wasMessageDeletedRecently(id) {
            skipped.append(id)
            continue
        }
        let queued: QueuedCloudDeletions
        if let current = queuedDeletions[id.peerId] {
            queued = current
        } else {
            queued = QueuedCloudDeletions(transaction: transaction, peerId: id.peerId)
            queuedDeletions[id.peerId] = queued
        }
        if queued.contains(id) {
            skipped.append(id)
        } else {
            result.append(message)
        }
    }
    if !skipped.isEmpty {
        Logger.shared.log(logTag, "\(logPrefix): not storing \(skipped): deleted while the fetch was in flight, or its deletion is queued")
    }
    return result
}

/// The messages of `peerId` a queued cloud deletion removes (`OperationLogTags.CloudChatRemoveMessages`): each
/// removal's ids, and each whole-chat clear's ids up to its top (one with no thread and no date range).
private struct QueuedCloudDeletions {
    private var ids = Set<MessageId>()
    private var clearedUpTo: [MessageId.Namespace: MessageId.Id] = [:]

    init(transaction: Transaction, peerId: PeerId) {
        var ids = Set<MessageId>()
        var clearedUpTo: [MessageId.Namespace: MessageId.Id] = [:]
        transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.CloudChatRemoveMessages, { entry in
            if let operation = entry.contents as? CloudChatRemoveMessagesOperation {
                ids.formUnion(operation.messageIds)
            } else if let operation = entry.contents as? CloudChatClearHistoryOperation, operation.threadId == nil, operation.minTimestamp == nil, operation.maxTimestamp == nil {
                let namespace = operation.topMessageId.namespace
                clearedUpTo[namespace] = max(clearedUpTo[namespace] ?? 0, operation.topMessageId.id)
            }
            return true
        })
        self.ids = ids
        self.clearedUpTo = clearedUpTo
    }

    func contains(_ id: MessageId) -> Bool {
        if self.ids.contains(id) {
            return true
        }
        if let upTo = self.clearedUpTo[id.namespace], id.id <= upTo {
            return true
        }
        return false
    }
}

/// `messages`, each one edited since `since` replaced by its edit (`Transaction.recentMessageEdit`; owner decision
/// 2026-10-25, the edit counterpart of D2). The update replay records every edit it receives, applied to the stored
/// message or, with none stored, to nothing; an answer to a request that went out before the edit can predate it,
/// and storing that answer's message would undo the edit or show the old content. The edit carries the whole message
/// as the server sent it after the change, so it is stored in the answer's place, where the answer put it. `since` is
/// when the request went out, on `FetchedAnswerAge`'s clock: an edit recorded before then is in the answer, which may
/// be newer still. A `since` earlier than the request (a fetch of several requests, timed from its first) is safe: an
/// edit made between the two is stored over an answer that already holds it, or a later edit whose own update then
/// rewrites the message. Applied wherever `fetchedMessagesWithoutRecentDeletions` is, after it: by every history fill
/// to its answer and to the reply targets its follow-up fetches, and by the account reset and the chat-list hole fill
/// to the top messages and their reply targets. A replacement is logged under `logTag` as
/// `logPrefix: storing the edits of [...]`.
///
/// An update that changes one part of a message, its reactions (`updateMessageReactions`) or its poll's results
/// (`updateMessagePoll`), is recorded as that part alone, for the message stored or not (`recordRecentReactions`,
/// `recordRecentPollResults`): an answer message holding it takes the update merged as the replay merges it, the rest as
/// the answer brought it, after the edit (an edit supersedes the parts recorded before it). Logged as `logPrefix:
/// storing the updated reactions or polls of [...]` (truth seeds 340 and 849 of 251-1000: a fill answered before a
/// reaction undid it, in the message and in its confirmed key).
func fetchedMessagesWithRecentEdits(transaction: Transaction, messages: [StoreMessage], since: Double, logTag: String, logPrefix: String) -> [StoreMessage] {
    var replaced: [MessageId] = []
    var updatedParts: [MessageId] = []
    let result = messages.map { message -> StoreMessage in
        guard case let .Id(id) = message.id else {
            return message
        }
        var message = message
        if let edit = transaction.recentMessageEdit(id, since: since) {
            replaced.append(id)
            message = edit
        }
        if let updated = storeMessageWithRecentParts(transaction: transaction, message: message, id: id, since: since) {
            updatedParts.append(id)
            message = updated
        }
        return storeMessageKeepingOpenedMedia(transaction: transaction, message: message, id: id) ?? message
    }
    if !replaced.isEmpty {
        Logger.shared.log(logTag, "\(logPrefix): storing the edits of \(replaced): edited while the fetch was in flight")
    }
    if !updatedParts.isEmpty {
        Logger.shared.log(logTag, "\(logPrefix): storing the updated reactions or polls of \(updatedParts): updated while the fetch was in flight")
    }
    return result
}

/// `message` with its timed or view-once media as the stored copy has it, when that one was already opened: its countdown,
/// or the expired content. An opened media never comes back unopened, so such an answer predates the opening.
private func storeMessageKeepingOpenedMedia(transaction: Transaction, message: StoreMessage, id: MessageId) -> StoreMessage? {
    guard let index = message.attributes.firstIndex(where: { $0 is AutoclearTimeoutMessageAttribute }), message.media.contains(where: { $0 is TelegramMediaImage || $0 is TelegramMediaFile }), let stored = transaction.getMessage(id) else {
        return nil
    }
    var attributes = message.attributes
    var media = message.media
    if stored.media.contains(where: { $0 is TelegramMediaExpiredContent }) {
        attributes.remove(at: index)
        media = stored.media
    } else if let timer = stored.attributes.first(where: { $0 is AutoclearTimeoutMessageAttribute }) as? AutoclearTimeoutMessageAttribute, let countdownBeginTime = timer.countdownBeginTime, countdownBeginTime != 0 {
        attributes[index] = timer
    } else {
        return nil
    }
    return StoreMessage(id: id, customStableId: message.customStableId, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo, authorId: message.authorId, text: message.text, attributes: attributes, media: media)
}

/// The parts `recordMessagePart` keeps of a message for TelegramCore.
private enum RecentMessagePart {
    /// A reaction update's `Api.MessageReactions`.
    static let reactions: Int32 = 0
    /// A poll update's `Api.PollResults`.
    static let pollResults: Int32 = 1
}

/// Records a reaction update of message `id` for the fetches in flight (`fetchedMessagesWithRecentEdits`).
func recordRecentReactions(transaction: Transaction, id: MessageId, reactions: Api.MessageReactions) {
    transaction.recordMessagePart(reactions, part: RecentMessagePart.reactions, of: id)
}

/// Records a poll update's results for message `id` for the fetches in flight (`fetchedMessagesWithRecentEdits`).
func recordRecentPollResults(transaction: Transaction, id: MessageId, results: Api.PollResults) {
    transaction.recordMessagePart(results, part: RecentMessagePart.pollResults, of: id)
}

/// `message` with the reaction and poll updates recorded since `since` merged in as the replay merges them
/// (`applyUpdateMessageReactions`, `applyUpdateMessagePoll`); nil when none was recorded.
private func storeMessageWithRecentParts(transaction: Transaction, message: StoreMessage, id: MessageId, since: Double) -> StoreMessage? {
    var changed = false
    var attributes = message.attributes
    if let reactions = transaction.recentMessagePart(RecentMessagePart.reactions, of: id, since: since) as? Api.MessageReactions {
        if let index = attributes.firstIndex(where: { $0 is ReactionsMessageAttribute }), let current = attributes[index] as? ReactionsMessageAttribute {
            attributes[index] = current.withUpdatedResults(reactions)
        } else {
            attributes.append(ReactionsMessageAttribute(apiReactions: reactions))
        }
        changed = true
    }
    var media = message.media
    if let results = transaction.recentMessagePart(RecentMessagePart.pollResults, of: id, since: since) as? Api.PollResults {
        let resultsMin: Bool
        switch results {
        case let .pollResults(data):
            resultsMin = (data.flags & (1 << 0)) != 0
        }
        for index in media.indices {
            if let poll = media[index] as? TelegramMediaPoll {
                media[index] = poll.withUpdatedResults(TelegramMediaPollResults(apiResults: results), min: resultsMin)
                changed = true
            }
        }
    }
    if !changed {
        return nil
    }
    return StoreMessage(id: id, customStableId: message.customStableId, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo, authorId: message.authorId, text: message.text, attributes: attributes, media: media)
}

/// How old an answer may be when it is stored, so that `fetchedMessagesWithoutRecentDeletions` still sees every
/// deletion the answer can predate. Postbox keeps a deletion on its record for
/// `Transaction.recentlyDeletedMessagesLifetime` (5 minutes), and the waits between an answer and its store
/// have no bound: a fill's confirmation, a forum fill's thread resolution and the chat-list requests of the reset and
/// the chat-list fill all retry until they succeed. An answer older than `maximum` when it is stored may predate a
/// deletion the record has already forgotten, so it is not stored: a history fill applies only its confirmation of
/// what was already stored (which touches only messages still at the version they were read at, so it is safe at
/// any age), the reset and the chat-list fill write nothing; each closes nothing and is made again (the
/// never-give-up rule). The times are on the record's clock, the system uptime,
/// which a change of the wall clock does not move.
enum FetchedAnswerAge {
    /// The record's lifetime less a margin, `min(30 s, lifetime / 2)`: 270 s for the 5-minute record. The margin
    /// covers the answer's own flight: a deletion the answer predates was recorded after the server produced
    /// the answer, which is at most that flight before it arrived.
    static let defaultMaximum: Double = Transaction.recentlyDeletedMessagesLifetime - min(30.0, Transaction.recentlyDeletedMessagesLifetime / 2.0)

    /// The oldest an answer may be when it is stored, in seconds. Tests shorten it (and restore it); nothing
    /// else writes it.
    static var maximum: Double = FetchedAnswerAge.defaultMaximum

    /// Now, on the record's clock.
    static func now() -> Double {
        return ProcessInfo.processInfo.systemUptime
    }

    /// Whether an answer that arrived at `answeredAt` (a `now()`) is too old to store now.
    static func isTooOldToStore(answeredAt: Double) -> Bool {
        return FetchedAnswerAge.now() - answeredAt > FetchedAnswerAge.maximum
    }

    /// How long the account reset or a chat-list hole fill waits before its `n`-th restart in a row after answers
    /// too old to store (`n` from 1): 1 s, doubling up to 60 s, the curve `AccountStateManager.consecutiveResetDelay`
    /// follows from its second reset on. The wait keeps attempts that stay slower than `maximum` from following each
    /// other back to back.
    /// They never stop. Tests replace it (and restore it); nothing else writes it.
    static var staleRestartDelay: (Int) -> Double = { n in
        return min(60.0, Double(1 << min(max(n - 1, 0), 6)))
    }
}

/// Reads, in the fill's parsing transaction (after the answer arrived, before anything is written), the
/// stored Cloud messages of the chat inside `filledRange` that the answer does not hold, and plans their
/// confirmation; then the versions of the batch and of the answer's stored messages. Nil when the fill is
/// out of scope or nothing stored is left out, the normal case: the fill then proceeds exactly as before,
/// and the candidate read is its only added cost.
func historyFillReconciliation(transaction: Transaction, peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, direction: MessageHistoryViewRelativeHoleDirection, filledRange: ClosedRange<MessageId.Id>, storeMessages: [StoreMessage]) -> HistoryFillReconciliation? {
    let candidates = historyFillCandidates(transaction: transaction, peer: peer, peerInput: peerInput, namespace: namespace, space: space, direction: direction, filledRange: filledRange, storeMessages: storeMessages)
    if candidates.isEmpty {
        return nil
    }
    let plan = historyFillConfirmationPlan(candidates: candidates, direction: direction, filledRange: filledRange, limit: historyFillConfirmationLimit)
    return HistoryFillReconciliation(plan: plan, versions: historyFillVersions(transaction: transaction, ids: plan.batch), answerVersions: historyFillAnswerVersions(transaction: transaction, storeMessages: storeMessages))
}

/// The stored Cloud messages of the chat inside `filledRange` that the answer does not hold, nearest the edge first
/// (`historyFillReconciliation`'s read): at most a round's worth, the answer's own and the nearest one left over on each
/// side. Empty when the fill is out of scope (`historyFillReconciles`) or nothing stored is left out.
func historyFillCandidates(transaction: Transaction, peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, direction: MessageHistoryViewRelativeHoleDirection, filledRange: ClosedRange<MessageId.Id>, storeMessages: [StoreMessage]) -> [MessageId] {
    if !historyFillReconciles(peerInput: peerInput, namespace: namespace, space: space) {
        return []
    }
    var threadId: Int64?
    if case let .direct(_, inputThreadId) = peerInput {
        threadId = inputThreadId
    }
    var answerIds = Set<MessageId>()
    for message in storeMessages {
        if case let .Id(id) = message.id {
            answerIds.insert(id)
        }
    }
    // Of the stored ids nearest the edge, at most `answerIds.count` are the answer's own, so this many hold
    // the round's candidates and the nearest candidate left over on each side.
    let limit = historyFillConfirmationLimit + 1 + answerIds.count
    let storedIds: [MessageId]
    switch space {
    case .everywhere:
        storedIds = historyFillStoredIdsNearEdge(transaction: transaction, peerId: peer.id, threadId: threadId, namespace: namespace, tag: nil, direction: direction, filledRange: filledRange, limit: limit)
    case let .tag(tag):
        // In a tag fill only the stored messages carrying the tag count: the tag's own index (a thread's, in a
        // thread's fill), inside `filledRange`.
        storedIds = historyFillStoredIdsNearEdge(transaction: transaction, peerId: peer.id, threadId: threadId, namespace: namespace, tag: tag, direction: direction, filledRange: filledRange, limit: limit)
    case .customTag:
        storedIds = []
    }
    return storedIds.filter { id in
        return id.peerId == peer.id && id.namespace == namespace && filledRange.contains(id.id) && !answerIds.contains(id)
    }
}

/// `stableVersion` of each of `ids` that is stored, read now.
func historyFillVersions(transaction: Transaction, ids: [MessageId]) -> [MessageId: UInt32] {
    var versions: [MessageId: UInt32] = [:]
    for id in ids {
        if let message = transaction.getMessage(id) {
            versions[id] = message.stableVersion
        }
    }
    return versions
}

/// `stableVersion` of each answer message already stored, read now (`HistoryFillReconciliation.answerVersions`).
func historyFillAnswerVersions(transaction: Transaction, storeMessages: [StoreMessage]) -> [MessageId: UInt32] {
    var answerIds = Set<MessageId>()
    for message in storeMessages {
        if case let .Id(id) = message.id {
            answerIds.insert(id)
        }
    }
    return historyFillVersions(transaction: transaction, ids: Array(answerIds))
}
