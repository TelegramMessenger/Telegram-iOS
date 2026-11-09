# Task D4: One ghost-tail confirm step for the account reset and the chat-list hole fill

## Goal

The account reset and the chat-list hole fill read the stored messages above each fetched dialog's top message and
confirm them with the server before their transaction. Today they do it in two shapes (a private helper in
ResetState.swift, the same steps inline in `fetchChatListHole`). Make both call one helper in
StoredMessageConfirmation.swift that returns the confirmation and the read versions, and log the same "confirming"
line for both. No behaviour change (one extra log line on the fill, see Design).

## Today (HEAD 2ffe3d39aa)

- `State/ResetState.swift:6-12` `private struct ResetGhostTail { confirmation; versions }`; `:14-18`
  `FetchedAccountReset { chats; ghostTail: ResetGhostTail? }`; `:20-41` `private func confirmResetGhostTail(...)`:
  transaction -> `storedCloudMessagesAboveTopMessages`, `.single(nil)` when empty, log
  `"account reset: confirming N stored message(s) above the fetched top messages"`, then
  `confirmStoredMessages(... source: .network(network), ids:, knownPeers: fetchedChats.peers)` mapped to
  `ResetGhostTail`. Called at `:59`. Applied at `:107-113` with `ghostTail.confirmation` / `ghostTail.versions`.
- `State/Holes.swift:1348-1372`, `fetchChatListHole`: `typealias FetchedChatsWithGhostTail = (fetchedChats:,
  ghostTail: StoredMessageConfirmation?, ghostTailVersions:)` and the same transaction / empty check /
  `confirmStoredMessages` inline, without the "confirming" log line. Applied at `:1398-1404`, which logs
  `"chat list hole fill: N stored messages above the dialogs' top messages, D deleted"` after the apply.
- `State/StoredMessageConfirmation.swift:369-412`: `storedCloudMessagesAboveTopMessages` (the shared read), the
  last declaration in the file.

## Design

- Append to StoredMessageConfirmation.swift (after `storedCloudMessagesAboveTopMessages`):
  - `struct ConfirmedGhostTail { let confirmation: StoredMessageConfirmation; let versions: [MessageId: UInt32] }`,
    with the same field names `ResetGhostTail` had, so the reset's apply block (`:112`) compiles unchanged.
  - `func confirmStoredMessagesAboveTopMessages(postbox:network:accountPeerId:fetchedChats:logPrefix:) ->
    Signal<ConfirmedGhostTail?, NoError>`: exactly the body of `confirmResetGhostTail`, the log line prefixed with
    `logPrefix` (`"account reset"` gives the reset's current text verbatim).
- ResetState: delete `ResetGhostTail` and `confirmResetGhostTail`, type `FetchedAccountReset.ghostTail` as
  `ConfirmedGhostTail?`, call the helper at the old call site. The reset-specific reason for confirming first (the
  reset stores the top messages with `.UpperHistoryBlock`, which removes the hole above them, so a deleted candidate
  would show at once) moves from the deleted doc comment to a comment at the call site.
- Holes.swift: replace only the inline read-and-confirm with the helper and map its result into the existing
  `FetchedChatsWithGhostTail` tuple (`ghostTail?.confirmation`, `ghostTail?.versions ?? [:]`). The tuple's shape and
  the apply block (`:1398-1404`) stay byte-identical, because area B edits the two apply blocks (owner decision D1:
  forward the deleted ids as deletion events) and must compose with this task in either order.
- Logging, made consistent: the helper logs `"<prefix>: confirming N stored message(s) above the fetched top
  messages"` for both callers before the requests (the fill gains that line; the reset's text is unchanged);
  `applyStoredMessageConfirmation` already logs its own result line for both. The fill's post-apply summary line is
  in the apply block, which is area B's, and stays as it is; the reset gets no post-apply line here for the same
  reason.
- Equivalence: same transaction, same `storedCloudMessagesAboveTopMessages` read, same `.single(nil)` on no
  candidates (the fill maps nil to its old `(fetchedChats, nil, [:])`), same `confirmStoredMessages` arguments
  (`source: .network(network)`, `knownPeers: fetchedChats.peers`). The extra `map` in the fill is synchronous and
  adds no queue hop.
- Rejected: returning a tuple `(StoredMessageConfirmation, [MessageId: UInt32])?`. A named struct reads better at both
  call sites and keeps `ghostTail.confirmation` / `ghostTail.versions` in the reset as they are.
- Rejected: changing `FetchedChatsWithGhostTail` to carry `ConfirmedGhostTail?`; that rewrites the fill's apply
  block, which is area B's region.

## Edits

`tasks-D.json` entry `D4`, 4 replacements:

1. `StoredMessageConfirmation.swift`, appended after `storedCloudMessagesAboveTopMessages` (anchor
   `    return (ids, versions)\n}\n`):
```swift

/// A fetched chat-list page's ghost tail, confirmed: the server's answer for the stored Cloud messages above
/// each fetched dialog's top message (`storedCloudMessagesAboveTopMessages`), and the `stableVersion` each had
/// when it was read. `applyStoredMessageConfirmation` applies the answer only to a candidate still at that
/// version, so a newer write wins.
struct ConfirmedGhostTail {
    let confirmation: StoredMessageConfirmation
    let versions: [MessageId: UInt32]
}

/// The "read candidates, confirm" step the account reset and the chat-list hole fill share (spec section 3
/// point 3 of the differenceTooLong design). Reads the ghost tail of `fetchedChats` in a transaction of its
/// own and confirms it with `confirmStoredMessages` through `.network`. A channel is asked with the page's
/// own access hash (`knownPeers`): the page's peers are stored only by the caller's transaction, which runs
/// after this one. `confirmStoredMessages` retries until it gets an answer. With no candidates, the normal
/// case, nothing is requested and the result is nil. `logPrefix` names the caller in the State log line that
/// counts the candidates.
///
/// Both callers apply the result inside the transaction that stores the page, after storing its messages and
/// before resetting the read states.
func confirmStoredMessagesAboveTopMessages(postbox: Postbox, network: Network, accountPeerId: PeerId, fetchedChats: FetchedChatList, logPrefix: String) -> Signal<ConfirmedGhostTail?, NoError> {
    return postbox.transaction { transaction -> (ids: [MessageId], versions: [MessageId: UInt32]) in
        return storedCloudMessagesAboveTopMessages(transaction: transaction, fetchedChats: fetchedChats)
    }
    |> mapToSignal { candidates -> Signal<ConfirmedGhostTail?, NoError> in
        if candidates.ids.isEmpty {
            return .single(nil)
        }
        Logger.shared.log("State", "\(logPrefix): confirming \(candidates.ids.count) stored message(s) above the fetched top messages")
        return confirmStoredMessages(accountPeerId: accountPeerId, postbox: postbox, source: .network(network), ids: candidates.ids, knownPeers: fetchedChats.peers)
        |> map { confirmation -> ConfirmedGhostTail? in
            return ConfirmedGhostTail(confirmation: confirmation, versions: candidates.versions)
        }
    }
}
```
2. `ResetState.swift` lines 6-42 (the `ResetGhostTail` struct, `FetchedAccountReset`, `confirmResetGhostTail` and the
   blank line after it) become:
```swift
/// What the reset's transaction writes from the network.
private struct FetchedAccountReset {
    let chats: FetchedChatList
    let ghostTail: ConfirmedGhostTail?
}

```
3. `ResetState.swift`, the call in `_internal_resetAccountState` (the `|> map { ghostTail -> FetchedAccountReset in`
   below it is unchanged):
```swift
        // The ghost tail is confirmed before the reset's transaction. The reset stores the top messages with
        // `.UpperHistoryBlock`, which removes the hole from them upward, so a candidate deleted during the gap
        // would otherwise be shown at once and become the chat-list preview.
        return confirmStoredMessagesAboveTopMessages(postbox: postbox, network: network, accountPeerId: accountPeerId, fetchedChats: fetchedChats, logPrefix: "account reset")
```
4. `Holes.swift`, `fetchChatListHole`: the `return postbox.transaction { ... storedCloudMessagesAboveTopMessages ... }
   |> mapToSignal { candidates -> ... }` block (`:1359-1372`) becomes (the comment above it is kept):
```swift
        return confirmStoredMessagesAboveTopMessages(postbox: postbox, network: network, accountPeerId: accountPeerId, fetchedChats: fetchedChats, logPrefix: "chat list hole fill")
        |> map { ghostTail -> FetchedChatsWithGhostTail? in
            let fetched: FetchedChatsWithGhostTail = (fetchedChats: fetchedChats, ghostTail: ghostTail?.confirmation, ghostTailVersions: ghostTail?.versions ?? [:])
            return fetched
        }
```

## Tests

None added (pure refactor). `ResetGhostTailTests`, `ChatListHoleFillTests` and `ResetCharacterizationTests` drive both
callers, with and without candidates, and are the check; no test asserts the log text.

```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D4 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D4 --tests   # 0 test edits
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D4 --prod
git grep -nw "confirmResetGhostTail\|ResetGhostTail" -- submodules/TelegramCore/Sources    # expect no output
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green, same count
```

(`ResetGhostTailTests` is a test class name and stays.) There is no RED step.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 441 tests and `//submodules/Postbox:PostboxTests` 193 (441 and 193 at HEAD 2ffe3d39aa).

+0 tests. TelegramCoreTests stays 441.

## Risks

- Composition with area B: this task touches neither apply block. If area B already changed the fill's
  `FetchedChatsWithGhostTail` tuple or the reset's `FetchedAccountReset`, re-check the anchors with `--check` first; the
  applier refuses rather than half-applying.
- Composition with area B's archived-dialogs fix (if planned): it edits the body of `storedCloudMessagesAboveTopMessages`;
  this task anchors only on its last two lines (`    return (ids, versions)` / `}`).
- Log volume: the fill gains one line per fill that has candidates (rare).

## Commit message

```
TelegramCore: one ghost-tail confirm step for the reset and the chat-list fill

The account reset had a private helper and the chat-list hole fill the
same steps inline: read the stored messages above the page's top
messages, then confirm them with the server. Both now call
confirmStoredMessagesAboveTopMessages, which returns the confirmation
with the read versions and logs the candidate count for either caller.
No behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
