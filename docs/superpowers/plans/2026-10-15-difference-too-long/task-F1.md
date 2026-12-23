# F1: history fills of private chats and basic groups confirm the stored messages their answer leaves out

Area C. Plan order: CONF (B), RS, RB, RC, RG (A), LF (B), **F1**, F2, F3, LIM, DBG (D), LOG (A).
Spec: `docs/superpowers/specs/2026-10-15-difference-too-long-design.md` section 4 (and 6, "Fill").
Apply: `python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py <repo root> F1 --tests`,
run the suite with `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` (RED below),
then `... F1 --prod`, run it again (GREEN).

## Goal

A `fetchMessageHistoryHole` fill of a private chat or a basic group (whole history, Cloud namespace, no thread)
closes its hole over `filledRange`, which claims the answer holds everything stored there. From this task on,
the stored Cloud messages of that range which the answer does not hold are confirmed with
`messages.getMessages` before anything is written: deleted when the server no longer has them, re-stored from
the fresh copy when it does. At most 200 per fill, the ones nearest the edge the fill started from; with more,
the hole closes only that far and the rest stays a hole for the next fill.

## Today (HEAD 9f61e6ca9c; the tasks before F1 do not touch these lines)

- `Holes.swift:423` `fetchMessageHistoryHole`. Request shapes `:463-964` (`messages.getHistory` for the whole
  history of a chat: `:574-619`). The request's retry `:966-985` has `maxRetries: 0`, so an RPC error ends in
  `nil`, and a nil result closes nothing.
- The parse transaction `:990-1272` builds `storeMessages` (`:1031-1043`) and the `StoredVersions` box
  (`:1045-1050`). `storeAndCloseHole` (`:1052-1210`) then, inside the WRITE transaction: stores the answer
  `.Random` (`:1054`), records versions of messages that reference outside the page (`:1055-1073`), computes
  `ids`/`fullIds` (`:1076-1129`) and `filledRange`/`strictFilledIndices` (`:1133-1181`) from the answer
  alone, removes the hole over `filledRange` (`:1183-1188`), advances a channel's `synchronizedUntilMessageId`
  (`:1190-1199`), `updatePeers` (`:1201`), returns the result (`:1203-1209`).
- `:1248-1269`: a forum resolves references before it stores (`withResolvedAssociatedMessages(resolveThreads:
  true)`); every other peer stores first and resolves references detached.
- Nothing compares the stored messages of `filledRange` with the answer. After `differenceTooLong`'s reset puts
  a hole over a chat's whole history, a message deleted during the gap stays stored under the hole and shows
  again once the fill closes it (spec section 1).

## Design

- **Hoist the filled-range computation, unchanged.** `:1074-1129` and `:1133-1181` move out of
  `storeAndCloseHole` into the parse transaction, just before it. They read nothing from the transaction (only
  `storeMessages`, `space`, `direction`, `minMaxRange`, `implicitelyFillHole`, the server counts, `count`,
  `peerInput`, `peer`, `accountPeerId`, `namespace`, `postbox.seedConfiguration`), so every fill computes the
  same values one transaction earlier. Rejected: a second, pure copy of the computation (two copies drift).
- **Candidates are read in the parse transaction**, which runs after the answer arrived and writes nothing
  (`historyFillReconciliation`, new file `HistoryFillReconciliation.swift`). Scope (`historyFillReconciles`):
  `.direct(_, threadId: nil)`, Cloud namespace, a `CloudUser`/`CloudGroup` peer that is not a bot forum
  (`isForumOrMonoForum`), space `.everywhere` (F2 adds tags). Saved Messages (`.direct(accountPeerId, nil)`)
  is in scope; its sublists (`threadId != nil`) are not. Every other fill gets nil and runs the old path
  unchanged. Decision beyond the spec's letter: a whole-chat fill of a bot forum (`.direct(bot, nil)`) is
  "direct, no thread" but is excluded too, so the forum store path (`resolveThreads: true`) stays untouched;
  its topics are threads, which the spec leaves out.
- **The read is bounded and by id**: area A's `Transaction.messageIdsInRange(peerId:namespace:range:limit:
  fromUpperBound:)` (task RG, `limit <= 0` = all, `fromUpperBound` = highest first). It reads
  `200 + 1 + answer count` ids from the edge's side (on each side of an `.aroundId` anchor): at most the
  answer's ids are not candidates, so that holds the round's 200 candidates and the nearest one left over on
  each side, which is all the plan needs. Rejected: reading every id of the range (a cleared history of N
  messages would read N ids per round), and index/timestamp-ordered reads (`getMessages(from:to:)`: an
  imported message has a new id and an old date).
- **The plan** (`historyFillConfirmationPlan`): candidates ordered by distance from the edge (downward range:
  `filledRange.upperBound`; upward: `filledRange.lowerBound`; around: the anchor; lower id on a tie), batch =
  the first 200; closed range = `filledRange` cut just before the nearest left-over candidate on each side of
  the edge. It always contains the edge (the nearest candidate is in the batch, so a left-over one is never the
  edge), so the view's next hole entry is a new, smaller one (F3 relies on this). For a range fill it is the
  same as "close down to the last confirmed candidate": the gap between the 200th and 201st candidate holds only
  this fill's own answer. Rejected: `[min(confirmed) ... max(confirmed)]` for `.aroundId`, which can leave the
  anchor inside the hole; a loading view then asks for the identical `.aroundId` entry, and
  `ManagedMessageHistoryHoles` suppresses a just-finished entry for 20 s.
- **Versions**: the same read records `stableVersion` of each batch candidate (`getMessage`, at most 200 renders,
  only when there are candidates). `applyStoredMessageConfirmation` (CONF) touches a candidate only while it is
  still that version, so an edit or deletion that lands during the confirmation wins.
- **Writes**: the store step becomes `store(confirmation)`: the two old branches, unchanged except that
  `storeAndCloseHole` gets the confirmation. No candidates: `store(nil)`, exactly the old path. Candidates:
  `confirmStoredMessages |> take(1) |> mapToSignal { store($0) }`; the store transaction adds the answer,
  applies the confirmation, removes the hole over the closed range, in that order (spec section 4 "Apply").
  Nothing is written before the confirmation answers (it retries every error, `retryRequest`); a disposed fill
  writes nothing. `removedIndices`/`strictRemovedIndices` report the closed range (the strict set is intersected
  with it only on a partial close).
- **`take(1)`**: `ManagedMessageHistoryHoles` drops a pending entry only when its fill completes, so the fill
  must complete right after the store.
- **The fill's own source** (controller ruling 1): the confirmation is
  `confirmStoredMessages(accountPeerId:postbox:source: source, ids:, knownPeers: parsedPeers)`, so it goes through
  the same `FetchMessageHistoryHoleSource` as the fill's request, and the answer's parsed peers serve as
  `knownPeers` (here only for `peerIsForum`: these fills confirm no channel).
  - A `.download` fill (`ChatHistoryPreloadManager.swift:115` fills private chats through a `Download`) now
    confirms through its download session like any other fill. The draft wrote nothing and returned nil for it,
    because `confirmStoredMessages` then took a `Network`; that branch is gone.
  - Rejected: closing a preload fill's hole unreconciled (the defect would survive for every preloaded chat,
    which after a reset is the top of the chat list).

## Edits

1. **New file** `submodules/TelegramCore/Sources/State/HistoryFillReconciliation.swift` (full code below):
   `historyFillConfirmationLimit`, `historyFillReconciles`, `HistoryFillConfirmationPlan`,
   `historyFillConfirmationPlan`, `historyFillStoredIdsNearEdge`, `HistoryFillReconciliation`,
   `historyFillReconciliation`.
2. `submodules/TelegramCore/Sources/State/Holes.swift`, replacement 1. Old: `:1052-1210`, from
   `/// Stores the fetched messages, closes the hole and reports what was filled.` through the closing `}` of
   `storeAndCloseHole`. New (full text below):
   - the filled-range block (`:1074-1129`, `:1133-1181`) first, byte-identical except 4 fewer spaces of
     indentation; the `print` stays inside `storeAndCloseHole`;
   - new `reconciliation`, `closedRange`, `closedStrictFilledIndices`;
   - `storeAndCloseHole: (Transaction, StoredMessageConfirmation?) -> FetchMessageHistoryHoleResult?`: the
     store and version lines unchanged, then `applyStoredMessageConfirmation` when both the confirmation and
     the reconciliation are non-nil, `removeHole(... range: closedRange)`, the channel block (still on
     `filledRange`, which equals `closedRange` for a channel) and `updatePeers` unchanged, and the result built
     from `closedRange`/`closedStrictFilledIndices`.
3. `Holes.swift`, replacement 2. Old: `:1248-1269`, the `if peer.isForumOrMonoForum { ... } else { ... }`
   store branch. New: that branch wrapped in `let store: (StoredMessageConfirmation?) -> Signal<...> = {
   confirmation in ... }` (only `storeAndCloseHole(transaction)` -> `storeAndCloseHole(transaction,
   confirmation)` changes), then the dispatch: no reconciliation -> `store(nil)`; otherwise log and
   `confirmStoredMessages(…, source: source, …, knownPeers: parsedPeers) |> take(1) |> mapToSignal { store($0) }`,
   for every source, `.download` included.

Reviewer check for the hoist (run from the repo root after `--prod`): the moved lines must equal the old ones
minus 4 leading spaces, e.g. `git show 9f61e6ca9c:submodules/TelegramCore/Sources/State/Holes.swift | sed -n
1074,1129p | sed 's/^    //'` against the new file's lines after `// What the answer fills is decided ...`.

### New file `HistoryFillReconciliation.swift`

```swift
import Foundation
import Postbox

/// How many stored messages one confirmation round of a history fill checks (spec 2026-10-15 §4,
/// docs/superpowers/specs/2026-10-15-difference-too-long-design.md).
let historyFillConfirmationLimit = 200

/// Whether a history fill reconciles the range it closes (spec §4): a fill of a private chat or a basic
/// group (Saved Messages included), in the Cloud namespace, with no thread. Channels keep their own
/// validation; Saved Messages sublists and bot forums are threads and keep their fills as they are.
func historyFillReconciles(peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace) -> Bool {
    guard case let .direct(peerId, threadId) = peerInput, threadId == nil else {
        return false
    }
    if namespace != Namespaces.Message.Cloud {
        return false
    }
    if peerId.namespace != Namespaces.Peer.CloudUser && peerId.namespace != Namespaces.Peer.CloudGroup {
        return false
    }
    if peer.isForumOrMonoForum {
        return false
    }
    switch space {
    case .everywhere:
        return true
    case .tag, .customTag:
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
    /// rest stays a hole for the next fill. It always holds the edge (the start of a `.range`, the anchor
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

/// The stored ids of `filledRange` nearest the edge a fill started from, by id (`messageIdsInRange`, so
/// an imported message with a new id and an old date is where its id puts it): at most `limit` from the
/// edge's side of a `.range`, at most `limit` on each side of an `.aroundId` anchor. Those are all
/// `historyFillConfirmationPlan` needs: the round's candidates and the nearest one left over on each side.
func historyFillStoredIdsNearEdge(transaction: Transaction, peerId: PeerId, namespace: MessageId.Namespace, direction: MessageHistoryViewRelativeHoleDirection, filledRange: ClosedRange<MessageId.Id>, limit: Int) -> [MessageId] {
    switch direction {
    case let .range(start, end):
        // A downward fill starts at the top of the range, an upward one at its bottom.
        return transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: filledRange, limit: limit, fromUpperBound: start.id > end.id)
    case let .aroundId(anchor):
        var result: [MessageId] = []
        if anchor.id >= filledRange.lowerBound {
            result.append(contentsOf: transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: filledRange.lowerBound ... min(anchor.id, filledRange.upperBound), limit: limit, fromUpperBound: true))
        }
        if anchor.id < filledRange.upperBound {
            result.append(contentsOf: transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: max(anchor.id + 1, filledRange.lowerBound) ... filledRange.upperBound, limit: limit, fromUpperBound: false))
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
}

/// Reads, in the fill's parsing transaction (after the answer arrived, before anything is written), the
/// stored Cloud messages of the chat inside `filledRange` that the answer does not hold, and plans their
/// confirmation. Nil when the fill is out of scope or nothing stored is left out, the normal case: the
/// fill then proceeds exactly as before, and this read is its only added cost.
func historyFillReconciliation(transaction: Transaction, peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, direction: MessageHistoryViewRelativeHoleDirection, filledRange: ClosedRange<MessageId.Id>, storeMessages: [StoreMessage]) -> HistoryFillReconciliation? {
    if !historyFillReconciles(peer: peer, peerInput: peerInput, namespace: namespace, space: space) {
        return nil
    }
    var answerIds = Set<MessageId>()
    for message in storeMessages {
        if case let .Id(id) = message.id {
            answerIds.insert(id)
        }
    }
    let storedIds: [MessageId]
    switch space {
    case .everywhere:
        // Of the stored ids nearest the edge, at most `answerIds.count` are the answer's own, so this many
        // hold the round's candidates and the nearest candidate left over on each side.
        storedIds = historyFillStoredIdsNearEdge(transaction: transaction, peerId: peer.id, namespace: namespace, direction: direction, filledRange: filledRange, limit: historyFillConfirmationLimit + 1 + answerIds.count)
    case .tag, .customTag:
        storedIds = []
    }
    let candidates = storedIds.filter { id in
        return id.peerId == peer.id && id.namespace == namespace && filledRange.contains(id.id) && !answerIds.contains(id)
    }
    if candidates.isEmpty {
        return nil
    }
    let plan = historyFillConfirmationPlan(candidates: candidates, direction: direction, filledRange: filledRange, limit: historyFillConfirmationLimit)
    var versions: [MessageId: UInt32] = [:]
    for id in plan.batch {
        if let message = transaction.getMessage(id) {
            versions[id] = message.stableVersion
        }
    }
    return HistoryFillReconciliation(plan: plan, versions: versions)
}
```

### `Holes.swift` replacement 1 (new text)

```swift
                    // What the answer fills is decided from the answer alone (none of this reads the
                    // transaction), so the stored messages it covers can be read before anything is written.
                    var filledRange: ClosedRange<MessageId.Id>
                    var strictFilledIndices: IndexSet
                    let ids = storeMessages.compactMap { message -> MessageId.Id? in
                        switch message.id {
                        case let .Id(id):
                            switch space {
                            case let .tag(tag):
                                if !message.tags.contains(tag) {
                                    return nil
                                } else {
                                    return id.id
                                }
                            case let .customTag(customTag, regularTag):
                                if let regularTag {
                                    if !message.tags.contains(regularTag) {
                                        return nil
                                    }
                                }
                                if !postbox.seedConfiguration.customTagsFromAttributes(message.attributes).contains(customTag) {
                                    return nil
                                }
                                return id.id
                            case .everywhere:
                                return id.id
                            }
                        case .Partial:
                            return nil
                        }
                    }
                    let fullIds = storeMessages.compactMap { message -> MessageId? in
                        switch message.id {
                        case let .Id(id):
                            switch space {
                            case let .tag(tag):
                                if !message.tags.contains(tag) {
                                    return nil
                                } else {
                                    return id
                                }
                            case let .customTag(customTag, regularTag):
                                if let regularTag {
                                    if !message.tags.contains(regularTag) {
                                        return nil
                                    }
                                }
                                if !postbox.seedConfiguration.customTagsFromAttributes(message.attributes).contains(customTag) {
                                    return nil
                                }
                                return id
                            case .everywhere:
                                return id
                            }
                        case .Partial:
                            return nil
                        }
                    }
                    
                    if ids.count == 0 || implicitelyFillHole {
                        filledRange = minMaxRange
                        strictFilledIndices = IndexSet()
                    } else {
                        let messageRange = ids.min()! ... ids.max()!
                        switch direction {
                        case let .aroundId(aroundId):
                            // The server's position facts behind aroundHoleFillRange were measured for
                            // messages.getHistory on a channel (no thread, the everywhere space, the Cloud
                            // namespace); every other request shape keeps the fetched span until traced.
                            var inferredRange: ClosedRange<MessageId.Id>?
                            if case let .direct(_, directThreadId) = peerInput, directThreadId == nil, case .everywhere = space, namespace == Namespaces.Message.Cloud {
                                inferredRange = aroundHoleFillRange(anchorId: aroundId.id, ids: ids, totalCount: serverCount, offsetIdOffset: serverOffsetIdOffset, inexact: serverInexact)
                            }
                            filledRange = inferredRange ?? (min(aroundId.id, messageRange.lowerBound) ... max(aroundId.id, messageRange.upperBound))
                            strictFilledIndices = IndexSet(integersIn: Int(min(aroundId.id, messageRange.lowerBound)) ... Int(max(aroundId.id, messageRange.upperBound)))
                            var shouldFillAround = false
                            if peerInput.requestThreadId(accountPeerId: accountPeerId, peer: peer) != nil || peerInput.requestSubPeerId(accountPeerId: accountPeerId, peer: peer) != nil {
                                shouldFillAround = true
                            }
                            if case .customTag = space {
                                shouldFillAround = true
                            }
                            
                            if shouldFillAround {
                                if ids.count <= count / 2 - 1 {
                                    filledRange = minMaxRange
                                }
                            }
                        case let .range(start, end):
                            if start.id <= end.id {
                                let minBound = start.id
                                let maxBound = messageRange.upperBound
                                filledRange = min(minBound, maxBound) ... max(minBound, maxBound)
                                
                                var maxStrictIndex = max(minBound, maxBound)
                                maxStrictIndex = min(maxStrictIndex, messageRange.upperBound)
                                strictFilledIndices = IndexSet(integersIn: Int(min(minBound, maxBound)) ... Int(maxStrictIndex))
                            } else {
                                let minBound = messageRange.lowerBound
                                let maxBound = start.id
                                filledRange = min(minBound, maxBound) ... max(minBound, maxBound)
                                
                                var maxStrictIndex = max(minBound, maxBound)
                                maxStrictIndex = min(maxStrictIndex, messageRange.upperBound)
                                strictFilledIndices = IndexSet(integersIn: Int(min(minBound, maxBound)) ... Int(maxStrictIndex))
                            }
                        }
                    }
                    
                    // Stored messages of a private chat or a basic group that the answer leaves out of
                    // `filledRange` are confirmed before anything is written (HistoryFillReconciliation.swift).
                    // Nil for every other fill and for a fill that left nothing out: those proceed as before.
                    let reconciliation = historyFillReconciliation(transaction: transaction, peer: peer, peerInput: peerInput, namespace: namespace, space: space, direction: direction, filledRange: filledRange, storeMessages: storeMessages)
                    let closedRange = reconciliation?.plan.closedRange ?? filledRange
                    let closedStrictFilledIndices: IndexSet
                    if closedRange == filledRange {
                        closedStrictFilledIndices = strictFilledIndices
                    } else {
                        closedStrictFilledIndices = strictFilledIndices.intersection(IndexSet(integersIn: Int(closedRange.lowerBound) ... Int(closedRange.upperBound)))
                    }
                    
                    /// Stores the fetched messages, applies the confirmation of the stored messages the answer
                    /// left out, closes the hole and reports what was filled.
                    let storeAndCloseHole: (Transaction, StoredMessageConfirmation?) -> FetchMessageHistoryHoleResult? = { transaction, confirmation in
                        let _ = transaction.addMessages(storeMessages, location: .Random)
                        var storedIds = Set<MessageId>()
                        for message in storeMessages {
                            if case let .Id(id) = message.id {
                                storedIds.insert(id)
                            }
                        }
                        // Only a message that references something outside this fetch can be re-added
                        // later; `getMessage` is a full render, so it runs for those alone.
                        for message in storeMessages {
                            guard case let .Id(id) = message.id else {
                                continue
                            }
                            let referencesOutside = message.attributes.contains(where: { attribute in
                                attribute.associatedMessageIds.contains(where: { !storedIds.contains($0) })
                            })
                            if referencesOutside, let stored = transaction.getMessage(id) {
                                storedVersions.byId[id] = stored.stableVersion
                            }
                        }
                        
                        if let confirmation = confirmation, let reconciliation = reconciliation {
                            applyStoredMessageConfirmation(transaction: transaction, accountPeerId: accountPeerId, mediaBox: postbox.mediaBox, confirmation: confirmation, versions: reconciliation.versions)
                        }
                        
                        print("fetchMessageHistoryHole for \(peerInput) space \(space) done")
                        
                        switch peerInput {
                        case let .direct(peerId, threadId):
                            transaction.removeHole(peerId: peerId, threadId: threadId, namespace: namespace, space: space, range: closedRange)
                        case .threadFromChannel:
                            break
                        }
                        
                        // A fill that reached the top of a channel's history knows that history is
                        // contiguous up to its newest id: the poll's next too-long answer seeds its gap
                        // hole from this value, and a stale one re-covered a range the fill had closed
                        // (measured 2026-10-13). Only an existing state is advanced; a state is never
                        // made up here, because its pts is the poll's to set.
                        if case let .direct(peerId, threadId) = peerInput, threadId == nil, case .everywhere = space, namespace == Namespaces.Message.Cloud, peerId.namespace == Namespaces.Peer.CloudChannel, filledRange.upperBound == Int32.max - 1, let maxId = ids.max() {
                            if let current = transaction.getPeerChatState(peerId) as? ChannelState, (current.synchronizedUntilMessageId ?? 0) < maxId {
                                transaction.setPeerChatState(peerId, state: current.withUpdatedSynchronizedUntilMessageId(maxId))
                            }
                        }
                        
                        updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
                        
                        return FetchMessageHistoryHoleResult(
                            removedIndices: IndexSet(integersIn: Int(closedRange.lowerBound) ... Int(closedRange.upperBound)),
                            strictRemovedIndices: closedStrictFilledIndices,
                            actualPeerId: storeMessages.first?.id.peerId,
                            actualThreadId: storeMessages.first?.threadId,
                            ids: fullIds
                        )
                    }
```

### `Holes.swift` replacement 2 (new text)

```swift
                    /// Stores what was fetched (applying `confirmation`, if any), then what it references.
                    let store: (StoredMessageConfirmation?) -> Signal<FetchMessageHistoryHoleResult?, NoError> = { confirmation in
                        if peer.isForumOrMonoForum {
                            // Topic headers read thread infos at render time: a forum resolves before it stores.
                            return withResolvedAssociatedMessages(postbox: postbox, source: source, accountPeerId: accountPeerId, parsedPeers: parsedPeers, storeMessages: storeMessages, resolveThreads: true, { transaction, additionalParsedPeers, additionalMessages -> FetchMessageHistoryHoleResult? in
                                let result = storeAndCloseHole(transaction, confirmation)
                                storeReferencedData(transaction, additionalParsedPeers, additionalMessages)
                                return result
                            })
                        } else {
                            // The view loads after one round trip; what the messages reference follows.
                            return postbox.transaction { transaction -> FetchMessageHistoryHoleResult? in
                                return storeAndCloseHole(transaction, confirmation)
                            }
                            |> mapToSignal { result -> Signal<FetchMessageHistoryHoleResult?, NoError> in
                                // Detached on purpose: ReplyThreadHistory disposes a fill as soon as the
                                // thread's hole changes, which the first transaction just did, and what
                                // the messages reference must still arrive.
                                let _ = withResolvedAssociatedMessages(postbox: postbox, source: source, accountPeerId: accountPeerId, parsedPeers: parsedPeers, storeMessages: storeMessages, resolveThreads: false, { transaction, additionalParsedPeers, additionalMessages -> Void in
                                    storeReferencedData(transaction, additionalParsedPeers, additionalMessages)
                                }).startStandalone()
                                return .single(result)
                            }
                        }
                    }
                    
                    guard let confirming = reconciliation else {
                        return store(nil)
                    }
                    Logger.shared.log("fetchMessageHistoryHole", "fetch for \(peerInput) space \(space): confirming \(confirming.plan.batch.count) stored message(s) left out, closing \(confirming.plan.closedRange) of \(filledRange)")
                    // Nothing is stored and no hole closes until the confirmation answers (it retries every
                    // error); a fill disposed meanwhile (its view went away) writes nothing. It goes through
                    // the fill's own source, so a preload fill (ChatHistoryPreloadManager, `.download`)
                    // confirms through its download session.
                    return confirmStoredMessages(accountPeerId: accountPeerId, postbox: postbox, source: source, ids: confirming.plan.batch, knownPeers: parsedPeers)
                    |> take(1)
                    |> mapToSignal { confirmation -> Signal<FetchMessageHistoryHoleResult?, NoError> in
                        return store(confirmation)
                    }
```

## Tests

New file `submodules/TelegramCore/Tests/StateSync/HistoryFillReconciliationTests.swift` (BUILD globs it). It
also holds the helpers F2 and F3 use: `HistoryFillApi` (basic-group message, request payloads) and a
`StateSyncTestCase` extension (`seedHistoryFillGroup`, `storeHistoryFillMessages` (one transaction, `.Random`,
so no hole moves), `addHistoryFillHole`, `historyFill`, `runHistoryFill`, `downwardFillDirection`,
`historyFillHoleSpaces`, `historyFillTaggedIds`). Kept out of `StateSyncApi.swift`/`StateSyncFixture.swift`,
which other areas extend.

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getMessages = "messages.getMessages"
private let getSavedHistory = "messages.getSavedHistory"

/// Api values the history-fill reconciliation tests need (HistoryFillReconciliationTests,
/// HistoryFillTagReconciliationTests, ManagedHistoryHolesLeftoverTests). Kept out of StateSyncApi,
/// which other suites extend.
enum HistoryFillApi {
    static func peerChat(_ chatId: Int64) -> Api.Peer {
        return .peerChat(.init(chatId: chatId))
    }

    /// `message#7600b9d3` in basic group `chatId` from user `fromUserId`: `from_id` flags.8; `mentioned`
    /// flags.4 and `media_unread` flags.5 when asked. A mention whose `media_unread` is clear has been
    /// read: it parses to `ConsumablePersonalMentionMessageAttribute(consumed: true)` and no
    /// `.unseenPersonalMessage` tag (StoreMessage_Telegram.swift).
    static func groupMessage(id: Int32, chatId: Int64, fromUserId: Int64, date: Int32, text: String = "text", mentioned: Bool = false, mediaUnread: Bool = false) -> Api.Message {
        var flags: Int32 = 1 << 8
        if mentioned {
            flags |= 1 << 4
        }
        if mediaUnread {
            flags |= 1 << 5
        }
        return .message(.init(flags: flags, flags2: 0, id: id, fromId: StateSyncApi.peerUser(fromUserId), fromBoostsApplied: nil, fromRank: nil, peerId: self.peerChat(chatId), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: nil, date: date, message: text, media: nil, replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// The exact bytes of `messages.getHistory` with these arguments (`offset_date` and `hash` are 0 in
    /// every history fill).
    static func getHistoryPayload(peer: Api.InputPeer, offsetId: Int32, addOffset: Int32, limit: Int32, maxId: Int32, minId: Int32) -> Data {
        return Api.functions.messages.getHistory(peer: peer, offsetId: offsetId, offsetDate: 0, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId, hash: 0).1.makeData()
    }

    /// The exact bytes of `messages.getMessages` asking for `ids` by id.
    static func getMessagesPayload(ids: [Int32]) -> Data {
        return Api.functions.messages.getMessages(id: ids.map { Api.InputMessage.inputMessageID(.init(id: $0)) }).1.makeData()
    }
}

extension StateSyncTestCase {
    /// A basic group the account is in, stored with chat-list inclusion and notification settings.
    @discardableResult
    func seedHistoryFillGroup(_ chatId: Int64) -> PeerId {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
        let group = TelegramGroup(id: peerId, title: "G\(chatId)", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        self.fixture.seedPeers([group])
        self.fixture.seedChat(peerId: peerId)
        return peerId
    }

    /// Incoming Cloud messages `ids` of `peerId`, dated `baseDate + id`, in one transaction and with
    /// `.Random`, so no hole moves: a reset leaves the stored messages of a chat under a hole over its
    /// whole history.
    func storeHistoryFillMessages(peerId: PeerId, ids: [Int32], text: String = "stored", authorId: PeerId? = nil, threadId: Int64? = nil, tags: MessageTags = [], attributes: [MessageAttribute] = []) {
        let messages = ids.map { id -> StoreMessage in
            return StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: self.baseDate + id, flags: [.Incoming], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: authorId ?? peerId, text: text, attributes: attributes, media: [])
        }
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages(messages, location: .Random)
        }
    }

    /// The hole a reset puts over a chat's whole history. `.everywhere` also covers every tag space.
    func addHistoryFillHole(_ peerId: PeerId) {
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
    }

    /// One fill as ManagedMessageHistoryHoles starts it: network source, Cloud namespace, count 100.
    func historyFill(peerInput: FetchMessageHistoryHoleThreadInput, direction: MessageHistoryViewRelativeHoleDirection, space: MessageHistoryHoleOperationSpace = .everywhere) -> Signal<FetchMessageHistoryHoleResult?, NoError> {
        return fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: peerInput, namespace: Namespaces.Message.Cloud, direction: direction, space: space, count: 100)
    }

    /// Runs `historyFill` and waits for its result (nil when it closed nothing).
    func runHistoryFill(peerInput: FetchMessageHistoryHoleThreadInput, direction: MessageHistoryViewRelativeHoleDirection, space: MessageHistoryHoleOperationSpace = .everywhere, file: StaticString = #filePath, line: UInt = #line) -> FetchMessageHistoryHoleResult? {
        return self.fixture.wait(self.historyFill(peerInput: peerInput, direction: direction, space: space), file: file, line: line) ?? nil
    }

    /// What a view anchored at the newest message asks for when the history from `startId` down is a hole.
    func downwardFillDirection(_ peerId: PeerId, from startId: Int32 = Int32.max - 1) -> MessageHistoryViewRelativeHoleDirection {
        return .range(start: self.messageId(peerId, startId), end: self.messageId(peerId, 1))
    }

    /// The hole of each space that contains `id`.
    func historyFillHoleSpaces(containing id: MessageId) -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] {
        return self.fixture.transaction { transaction -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] in
            return transaction.getHole(containing: id)
        } ?? [:]
    }

    /// Ids of the stored Cloud messages of `peerId` that carry `tag` (the tag's own index).
    func historyFillTaggedIds(_ peerId: PeerId, tag: MessageTags) -> [MessageId] {
        return self.fixture.transaction { transaction -> [MessageId] in
            return transaction.getMessageIndicesWithTag(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, tag: tag).map { $0.id }
        } ?? []
    }
}

/// History fills reconcile the stored messages their answer leaves out (spec 2026-10-15 §4,
/// docs/superpowers/specs/2026-10-15-difference-too-long-design.md). A fill closes its hole over
/// `filledRange`, which claims the answer holds everything stored there. For a private chat or a basic
/// group, a stored Cloud message of that range which the answer does not hold is confirmed with
/// messages.getMessages before anything is written: deleted when the server no longer has it, re-stored
/// from the fresh copy when it does. At most 200 per round, the ones nearest the edge the fill started
/// from; with more, the hole closes only that far. The fills are driven directly, as
/// ManagedMessageHistoryHoles starts them; no state manager runs.
final class HistoryFillReconciliationTests: StateSyncTestCase {
    /// The normal case: every stored message of the filled range 10...top is in the answer, so the fill
    /// sends nothing more and closes what it always closed. Stored 5 lies below the range: not looked at.
    func testFillWithNothingLeftOutSendsNoConfirmation() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [5, 10, 12])
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ])))

        let result = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertEqual(self.server.requestNames, [getHistory])
        XCTAssertEqual(result?.removedIndices, IndexSet(integersIn: 10 ... Int(Int32.max - 1)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 5)))
    }

    /// 11 was edited and 13 deleted during the gap. The answer [12, 10] leaves both out of the filled
    /// range 10...top, so one messages.getMessages confirms them: 13 is deleted, 11 is re-stored as the
    /// server has it now.
    func testFillDeletesWhatTheServerNoLongerHasAndRefreshesWhatItStillHas() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11, 12, 13], text: "old")
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12, text: "new"),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10, text: "new")
        ])))
        self.server.on(getMessages, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 11, peerUserId: 500, fromUserId: 500, date: self.baseDate + 11, text: "edited")
        ])))

        let result = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages])
        XCTAssertEqual(self.server.requests.last?.payload, HistoryFillApi.getMessagesPayload(ids: [11, 13]), "exactly the two stored messages the answer left out are asked for")
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 13)), "13 is gone from the server: deleted as a received deletion deletes")
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 11))?.text, "edited")
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 12))?.text, "new")
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 10))?.text, "new")
        XCTAssertEqual(result?.removedIndices, IndexSet(integersIn: 10 ... Int(Int32.max - 1)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }

    /// A basic group (CloudGroup) is in scope too: its message ids are account-wide, as a private chat's.
    func testBasicGroupFillDeletesWhatTheServerNoLongerHas() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let groupId = self.seedHistoryFillGroup(800)
        let authorId = StateSyncFixture.userPeerId(500)
        self.fixture.seedPeers([StateSyncFixture.makeUser(id: authorId, accessHash: 1, firstName: "U500")])
        self.storeHistoryFillMessages(peerId: groupId, ids: [20, 21], authorId: authorId)
        self.addHistoryFillHole(groupId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            HistoryFillApi.groupMessage(id: 20, chatId: 800, fromUserId: 500, date: self.baseDate + 20)
        ])))
        self.server.on(getMessages, .result(StateSyncApi.messages([])))

        let result = self.runHistoryFill(peerInput: .direct(peerId: groupId, threadId: nil), direction: self.downwardFillDirection(groupId))

        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages])
        XCTAssertNil(self.fixture.message(self.messageId(groupId, 21)))
        XCTAssertNotNil(self.fixture.message(self.messageId(groupId, 20)))
        XCTAssertEqual(result?.removedIndices, IndexSet(integersIn: 20 ... Int(Int32.max - 1)))
        XCTAssertEqual(self.fixture.holes(peerId: groupId), IndexSet(integersIn: 1 ... 19))
    }

    /// The history was cleared on another device during the gap: the answer is empty and all 250 stored
    /// messages are candidates. The first fill confirms the 200 nearest the top (51...250) and closes the
    /// hole only down to 51; 1...50 stay hidden. The next fill, from the leftover's top, finishes.
    func testClearedHistoryIsConfirmedTwoHundredAtATime() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: Array(1 ... 250))
        self.addHistoryFillHole(peerId)
        self.server.always(getHistory, { _ in .result(StateSyncApi.messages([])) })
        self.server.always(getMessages, { _ in .result(StateSyncApi.messages([])) })

        let first = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages])
        XCTAssertEqual(first?.removedIndices, IndexSet(integersIn: 51 ... Int(Int32.max - 1)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 50))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 250)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 51)))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 50)))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 1)))

        let second = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId, from: 50))

        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages, getHistory, getMessages])
        XCTAssertEqual(second?.removedIndices, IndexSet(integersIn: 1 ... 50))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet())
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 50)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 1)))
    }

    /// A fill around an anchor confirms the 200 candidates nearest the anchor (1...200 around 100) and
    /// closes up to the nearest one left over (201), so the anchor itself leaves the hole.
    func testAroundFillClosesAroundItsAnchor() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: Array(1 ... 250))
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([])))
        self.server.on(getMessages, .result(StateSyncApi.messages([])))

        let result = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: .aroundId(self.messageId(peerId, 100)))

        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages])
        XCTAssertEqual(result?.removedIndices, IndexSet(integersIn: 1 ... 200))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 201 ... Int(Int32.max - 1)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 1)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 100)))
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 200)))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 201)))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 250)))
    }

    /// A confirmation error is retried, and until the confirmation answers nothing is written: not the
    /// answer (12 is new), not a deletion, not the hole. Then everything lands in one transaction.
    func testConfirmationErrorWritesNothingUntilItSucceeds() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11])
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 12, peerUserId: 500, fromUserId: 500, date: self.baseDate + 12),
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ])))
        self.server.on(getMessages, .error(code: 500, text: "INTERNAL_SERVER_ERROR"))
        self.server.on(getMessages, .hold)

        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))

        XCTAssertTrue(self.server.waitForRequest(getMessages, count: 2, timeout: 10.0), "the confirmation was not retried after its error: \(self.server.requestNames)")
        XCTAssertEqual(self.server.requests.last?.payload, HistoryFillApi.getMessagesPayload(ids: [11]))
        XCTAssertTrue(results.values.isEmpty)
        XCTAssertNil(self.fixture.message(self.messageId(peerId, 12)), "the answer was stored before the confirmation answered")
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 11)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... Int(Int32.max - 1)))

        XCTAssertTrue(self.server.release(getMessages, with: .result(StateSyncApi.messages([]))))
        results.wait { !$0.isEmpty }

        XCTAssertNil(self.fixture.message(self.messageId(peerId, 11)))
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 12)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }

    /// 11 is written again (an edit arrived) while its confirmation is in flight. The server's answer
    /// omits it, but the newer write wins: it is left alone. The hole closes as planned.
    func testCandidateWrittenDuringTheConfirmationIsLeftAlone() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11], text: "old")
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10, text: "old")
        ])))
        self.server.on(getMessages, .hold)

        let results = self.fixture.observe(self.historyFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId)))

        XCTAssertTrue(self.server.waitForRequest(getMessages), "no confirmation was sent: \(self.server.requestNames)")
        self.storeHistoryFillMessages(peerId: peerId, ids: [11], text: "edited meanwhile")
        XCTAssertTrue(self.server.release(getMessages, with: .result(StateSyncApi.messages([]))))
        results.wait { !$0.isEmpty }

        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 11))?.text, "edited meanwhile")
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }

    /// An id answered as a message of another chat proves nothing about the candidate: it is neither
    /// deleted nor replaced, and nothing is stored in the other chat.
    func testIdAnsweredUnderAnotherChatIsLeftAlone() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        let otherPeerId = self.seedUserChat(600)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11], text: "old")
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10, text: "old")
        ])))
        self.server.on(getMessages, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 11, peerUserId: 600, fromUserId: 600, date: self.baseDate + 11, text: "other chat")
        ])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages])
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 11))?.text, "old")
        XCTAssertNil(self.fixture.message(self.messageId(otherPeerId, 11)))
        XCTAssertEqual(self.fixture.holes(peerId: peerId), IndexSet(integersIn: 1 ... 9))
    }

    /// Pin: a channel keeps its own validation. Stored 11, left out of the answer, is neither confirmed
    /// nor touched.
    func testChannelFillIsUnchanged() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channelId = self.seedChannel(310, pts: 20, storedMessageId: nil)
        self.fixture.storeMessage(peerId: channelId, id: 10, timestamp: self.baseDate + 10, authorId: nil, text: "stored", location: .Random)
        self.fixture.storeMessage(peerId: channelId, id: 11, timestamp: self.baseDate + 11, authorId: nil, text: "stored", location: .Random)
        self.addHistoryFillHole(channelId)
        self.server.on(getHistory, .result(StateSyncApi.channelMessages(pts: 20, [
            StateSyncApi.channelPost(id: 10, channelId: 310, date: self.baseDate + 10)
        ])))

        let result = self.runHistoryFill(peerInput: .direct(peerId: channelId, threadId: nil), direction: self.downwardFillDirection(channelId))

        XCTAssertEqual(self.server.requestNames, [getHistory])
        XCTAssertNotNil(self.fixture.message(self.messageId(channelId, 11)))
        XCTAssertEqual(result?.removedIndices, IndexSet(integersIn: 10 ... Int(Int32.max - 1)))
        XCTAssertEqual(self.fixture.holes(peerId: channelId), IndexSet(integersIn: 1 ... 9))
    }

    /// Pin: a Saved Messages sublist is a thread (`threadId` = the saved peer). An empty answer leaves
    /// stored 20 out, and nothing is confirmed or touched.
    func testSavedMessagesSublistFillIsUnchanged() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let accountPeerId = StateSyncFixture.accountPeerId
        let savedPeerId = self.seedUserChat(700)
        self.storeHistoryFillMessages(peerId: accountPeerId, ids: [20], authorId: accountPeerId, threadId: savedPeerId.toInt64())
        self.server.on(getSavedHistory, .result(StateSyncApi.messages([])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: accountPeerId, threadId: savedPeerId.toInt64()), direction: self.downwardFillDirection(accountPeerId))

        XCTAssertEqual(self.server.requestNames, [getSavedHistory])
        XCTAssertNotNil(self.fixture.message(self.messageId(accountPeerId, 20)))
    }
}
```

### Expected RED (tests applied, production not yet)

The file compiles before the production edit (it uses only existing APIs). CONF is already applied.

| Test | Before F1 `--prod` |
|---|---|
| `testFillWithNothingLeftOutSendsNoConfirmation` | passes (pin of the normal case; must stay green) |
| `testFillDeletesWhatTheServerNoLongerHasAndRefreshesWhatItStillHas` | fails: `requestNames` is `["messages.getHistory"]`, not `[..., "messages.getMessages"]`; the payload assertion ("exactly the two stored messages the answer left out are asked for"); `XCTAssertNil` "13 is gone from the server: deleted as a received deletion deletes"; 11's text is `"old"`, not `"edited"` |
| `testBasicGroupFillDeletesWhatTheServerNoLongerHas` | fails: `requestNames`; `XCTAssertNil` on 21 |
| `testClearedHistoryIsConfirmedTwoHundredAtATime` | fails: `requestNames`; `removedIndices` is `1...2147483646`, not `51...2147483646`; holes `[]`, not `1...50`; `XCTAssertNil` on 250 and 51; after the second fill `requestNames` is `[getHistory, getHistory]`, and 50 and 1 are still stored |
| `testAroundFillClosesAroundItsAnchor` | fails: `requestNames`; `removedIndices` is `1...2147483646`, not `1...200`; holes `[]`, not `201...2147483646`; `XCTAssertNil` on 1, 100, 200 |
| `testConfirmationErrorWritesNothingUntilItSucceeds` | fails after a 10 s wait: "the confirmation was not retried after its error: ["messages.getHistory"]"; payload; `results.values.isEmpty`; "the answer was stored before the confirmation answered"; holes; `release` returns false; `XCTAssertNil` on 11 |
| `testCandidateWrittenDuringTheConfirmationIsLeftAlone` | fails after a 5 s wait: "no confirmation was sent: ["messages.getHistory"]"; `release` returns false (the text and hole assertions pass) |
| `testIdAnsweredUnderAnotherChatIsLeftAlone` | fails: `requestNames` only |
| `testChannelFillIsUnchanged` | passes (pin: channels keep their own validation) |
| `testSavedMessagesSublistFillIsUnchanged` | passes (pin: threads are out of scope) |

After `--prod` all ten pass, and every existing test stays green (no other test runs a regular-chat fill;
`ForumHistoryFillTests` fills a forum channel, which is out of scope).

## Expected count

+10 tests (`HistoryFillReconciliationTests`). Executed 398 → 408 in plan order.

## Risks

- **Dependency on RG's signature**: `messageIdsInRange(peerId:namespace:range:limit:fromUpperBound:)` as
  written in `tasks-A.json` (RG). If RG changes it, `historyFillStoredIdsNearEdge` must follow.
- **The hoist must be exact**: check the moved block with the diff above; any change there alters every fill,
  channels and threads included.
- **No test covers the `.download` path** (the harness's worker sessions never answer). It is the same code with
  the fill's `source` passed through; read the dispatch: there must be no branch on the source.
- **A preload fill can now close its hole partially.** With more than 200 candidates it confirms 200 and closes
  that far; `HistoryPreloadEntry.startIfNeeded` starts once, so the leftover range stays a hole (hidden, never
  wrong) until the chat is opened and its view's fill (F3) continues it.
- **A preload confirmation holds the preload** while its request keeps failing, since it never gives up; the
  preload entry's disposal stops it.
- **Cost**: one bounded id read per in-scope fill (`<= 301 + 100` keys); with candidates, up to 200 renders for
  versions and one `messages.getMessages`. A message the server returns by id but leaves out of `getHistory`
  is re-stored by every fill that covers it while its range is a hole (no wrong deletion).
- **Order inside the store transaction**: answer, then confirmation, then `removeHole` (spec section 4). A
  reviewer should check `applyStoredMessageConfirmation` runs before `removeHole`.
- Swift 6.4 shape: none of the new closures has a weak/unowned capture list.

## Commit message

```
TelegramCore: history fills confirm the stored messages their answer leaves out

A fill of a private chat or basic group closes its hole over filledRange, which
claims the answer holds everything stored there. The stored Cloud messages of that
range the answer lacks are now confirmed with messages.getMessages before anything
is written: deleted when the server no longer has them, re-stored when it does. At
most 200 per fill, nearest the fill's edge; with more, the hole closes only that far.
The confirmation goes through the fill's own source, so a preload (Download)
fill confirms too. Channels, threads and tag fills are unchanged.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
