# Task R5: namespacesWithHolesFromPreviousState becomes [PeerId: Set<MessageId.Namespace>]; HoleFromPreviousState goes

## Goal

Since D2 (29cecdaf91) `HoleFromPreviousState` is an empty marker with a `mergedWith` that returns `self`, kept only so
D2 would not reshape the mutable state. The map it fills, `[PeerId: [MessageId.Namespace: HoleFromPreviousState]]`, is
a set of peer namespaces in disguise: every reader uses only the keys. Make it
`[PeerId: Set<MessageId.Namespace>]` and delete the marker.

## Today (HEAD 9911eafe4a)

- `Sources/Account/AccountIntermediateState.swift:164-171`: the doc comment and `struct HoleFromPreviousState { func
  mergedWith(_:) -> HoleFromPreviousState { return self } }`.
- `:231` `var namespacesWithHolesFromPreviousState: [PeerId: [MessageId.Namespace: HoleFromPreviousState]]`; the first
  initializer sets `[:]` (`:270`); the branch initializer takes and assigns it (`:274`, `:289`); `branch()` copies it.
- `merge(_:)` `:331-343`: for each peer of the other state, create an empty inner map if missing, then insert each
  namespace or `mergedWith` it (a no-op).
- `setNeedsHoleFromPreviousState(peerId:namespace:)` `:502-512`: the same, for one namespace.
- The one reader, `Sources/State/Sync/StateReplay.swift:398-415`: `for (peerId, namespaces) in …` / `for (namespace, _)
  in namespaces` computes each namespace's lower bound (`synchronizedUntilMessageId + 1` for a channel's cloud
  namespace, else the stored top + 1, else 1) into `holesFromPreviousStateMessageIds`, which `:1989-2004` turns into one
  `addHole` per id (`.everywhere` and `.tag(.pinned)`) after all operations.
- Producers, all marking `Namespaces.Message.Cloud`: `ChannelPolling.swift:254` (`resetChannels`, inside
  `if …, id.namespace == Namespaces.Message.Cloud`), `:543` (`pollChannel`, `channelDifferenceTooLong`),
  `SyncResolve.swift:910` (`resolveMissingPeerChatInfos`).
- Not persisted: `AccountMutableState` has no `Codable`/`PostboxCoding` conformance and no extension adding one
  (`git grep -n "extension AccountMutableState\|AccountMutableState *:" -- submodules` is empty); `HoleFromPreviousState`
  is referenced nowhere else, tests included.

## Design

```swift
/// The peer namespaces that get a hole above their stored top message when this state is replayed
/// (`setNeedsHoleFromPreviousState`; `replayFinalState` reads each top before it applies anything). Not persisted.
var namespacesWithHolesFromPreviousState: [PeerId: Set<MessageId.Namespace>]

mutating func setNeedsHoleFromPreviousState(peerId: PeerId, namespace: MessageId.Namespace) {
    self.namespacesWithHolesFromPreviousState[peerId, default: []].insert(namespace)
}

// in merge(_:)
for (peerId, namespaces) in other.namespacesWithHolesFromPreviousState {
    self.namespacesWithHolesFromPreviousState[peerId, default: []].formUnion(namespaces)
}

// in replayFinalState (StateReplay.swift:399), the only body line this fold touches
for namespace in namespaces {
```

The branch initializer's parameter is retyped the same way; `setNeedsHoleFromPreviousState` keeps its signature, so
its three callers are untouched.

Why behaviour is identical:

- **Same key sets.** Old `setNeeds…`: ensure the peer's entry, insert the namespace unless present (present: a no-op
  merge). New: `insert`, a no-op when present. Old `merge`: for every peer of `other`, ensure the entry (even for an
  empty inner map), insert each missing namespace. New: `[peerId, default: []].formUnion(…)`, whose mutating access
  inserts the default `[]` for a missing peer before the union, even for an empty set: the same entries. (An inner
  collection is never empty in practice: entries are only created by `setNeeds…` with one namespace.)
- **The reader uses the keys only**, and still iterates the outer dictionary, whose type and insertion sequence are
  unchanged.
- **Iteration order is not observable.** The outer container keeps its type (`Dictionary` keyed by `PeerId`). The
  inner one goes from a `Dictionary` to a `Set`, both hashed with the same per-instance seeding, so neither had a
  reproducible order; and every producer marks only `Namespaces.Message.Cloud`, so each inner collection holds exactly
  one element and its order cannot vary at all. What order would feed is the sequence of `addHole` calls, one pair per
  distinct `(peerId, namespace)`; those touch disjoint hole ranges and commute.
- **No encoding.** The state is in memory only (above).

## Edits

`tasks-R.json` entry `R5`: one new test file and 6 replacements (after R4, whose output the signature anchor matches):

1. `AccountIntermediateState.swift`: delete `HoleFromPreviousState` with its doc comment and the blank line after it.
2. The property: doc comment + `[PeerId: Set<MessageId.Namespace>]`.
3. The branch initializer's parameter type (anchored on
   `namespacesWithHolesFromPreviousState: [PeerId: [MessageId.Namespace: HoleFromPreviousState]], updatedOutgoingUniqueMessageIds: [Int64: Int32]`).
4. `merge(_:)`'s hole loop.
5. `setNeedsHoleFromPreviousState`'s body.
6. `StateReplay.swift`: `for (namespace, _) in namespaces {` becomes `for namespace in namespaces {`.

The first initializer's `self.namespacesWithHolesFromPreviousState = [:]` is unchanged (an empty dictionary literal of
the new type).

## Tests

New file `submodules/TelegramCore/Tests/StateSync/HolesFromPreviousStateTests.swift`, a direct unit test of the
reshaped container (marking twice keeps one namespace, a branch starts with the parent's marks, `merge` brings back the
union). It is written against the new type, so it lands with this task; there is no RED run on the old shape.

```swift
import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// `AccountMutableState.namespacesWithHolesFromPreviousState`: the peer namespaces whose stored top gets a hole above it
/// when the state is replayed. A channel poll on a branch marks its channel (`setNeedsHoleFromPreviousState`) and
/// `merge(_:)` brings the marks back: each peer namespace once, whichever branch marked it and however often.
final class HolesFromPreviousStateTests: XCTestCase {
    private func channelPeerId(_ id: Int64) -> PeerId {
        return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id))
    }

    private func makeState() -> AccountMutableState {
        let initialState = AccountInitialState(state: AuthorizedAccountState.State(pts: 100, qts: 5, date: 1_700_000_000, seq: 10), peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        return AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
    }

    func testBranchesMergeBackEachMarkedNamespaceOnce() {
        let first = self.channelPeerId(300)
        let second = self.channelPeerId(301)
        var parent = self.makeState()
        parent.setNeedsHoleFromPreviousState(peerId: first, namespace: Namespaces.Message.Cloud)

        // A branch starts with the parent's marks; marking a namespace again adds nothing.
        var firstBranch = parent.branch()
        firstBranch.setNeedsHoleFromPreviousState(peerId: first, namespace: Namespaces.Message.Cloud)
        XCTAssertEqual(firstBranch.namespacesWithHolesFromPreviousState, [first: [Namespaces.Message.Cloud]])
        var secondBranch = parent.branch()
        secondBranch.setNeedsHoleFromPreviousState(peerId: second, namespace: Namespaces.Message.Cloud)
        secondBranch.setNeedsHoleFromPreviousState(peerId: second, namespace: Namespaces.Message.Cloud)
        secondBranch.setNeedsHoleFromPreviousState(peerId: second, namespace: Namespaces.Message.Local)

        parent.merge(firstBranch)
        parent.merge(secondBranch)

        XCTAssertEqual(parent.namespacesWithHolesFromPreviousState, [
            first: [Namespaces.Message.Cloud],
            second: [Namespaces.Message.Cloud, Namespaces.Message.Local]
        ])
    }
}
```

The end-to-end path (a reset or `channelDifferenceTooLong` adding the hole above the stored top) is exercised by the
harness's channel-reset and difference tests but not asserted by any of them; this task does not add such a pin
(no new characterization tests in stage 3), and the hole computation in the replay is not edited beyond the loop header.

```sh
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R5 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R5 --tests
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R5 --prod
git grep -nw HoleFromPreviousState -- submodules   # no output (setNeedsHoleFromPreviousState is another word)
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+1 (`HolesFromPreviousStateTests`: 1): 506 (505 after R4; 493 at 9911eafe4a, +10 S/O, +2 R2, +1 here).

## Equivalence checks

- `setNeeds…` and `merge` produce the same key sets as before, including the peer entry `merge` created for any peer
  of `other` (the `default:` subscript's mutating access stores the default).
- The replay loop body is unchanged apart from `for namespace in namespaces`; `namespace` is the same `MessageId.Namespace`.
- The outer dictionary type and every write to it are in the same order as before.
- `git grep -nw HoleFromPreviousState`: no reference left; the type was internal and unencoded.
- The three producers are untouched and still mark only `Namespaces.Message.Cloud`.

## Commit message

```
TelegramCore: holes from the previous state are a set of namespaces

Since validateChannelPts went, HoleFromPreviousState carried nothing and
its mergedWith returned self: namespacesWithHolesFromPreviousState was a
set of peer namespaces stored as a dictionary of empty markers. It is a
[PeerId: Set<MessageId.Namespace>] now; setNeedsHoleFromPreviousState
inserts, merge unions, the replay iterates the namespaces, and the
marker goes. The state is never persisted, every producer marks only
the cloud namespace, and the outer dictionary is unchanged, so no order
or encoding changes. No behaviour change.

HolesFromPreviousStateTests pins the container: one mark per namespace,
branches start with the parent's marks, merge brings back the union.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
