# Task D2: Drop the write-only HoleFromPreviousState.validateChannelPts

## Goal

Remove `HoleFromPreviousState.validateChannelPts`, which every producer writes and `merge` combines but nothing reads,
together with the parameter that feeds it and the dead local that computes it. Behaviour does not change: the replay
uses only the map's keys.

## Today (HEAD 2ffe3d39aa)

- `Account/AccountIntermediateState.swift:164-178`: `struct HoleFromPreviousState { var validateChannelPts: Int32?;
  func mergedWith(_:) }`, `mergedWith` keeping the max of the two pts.
- `:509-519` `AccountMutableState.setNeedsHoleFromPreviousState(peerId:namespace:validateChannelPts:)` builds
  `HoleFromPreviousState(validateChannelPts:)` and stores or merges it under
  `namespacesWithHolesFromPreviousState[peerId][namespace]`; `merge(_:)` (`:338-349`) merges branches with
  `mergedWith`.
- The one reader, `State/Sync/StateReplay.swift:398-399`, iterates `for (namespace, _) in namespaces`: the value is
  ignored. `git grep -nw validateChannelPts -- submodules` finds only the struct, the function and the three callers.
- Callers: `State/Sync/ChannelPolling.swift:254-258` (`resetChannels`: a `var channelPts: Int32?` read from
  `channelStates` only to pass it), `:549` (`pollChannel`, `channelDifferenceTooLong`: passes `pts`),
  `State/Sync/SyncResolve.swift:910` (`resolveMissingPeerChatInfos`: passes the dialog's `pts`).

## Design

- Delete the field and the parameter; update the three call sites; delete the `channelPts` local in `resetChannels`
  (it existed only for the argument; `channelStates` is still used at `:237` and `:283`).
- Keep `HoleFromPreviousState` as an empty value type with `mergedWith` returning `self`, so the map's type, the
  `AccountMutableState` initializers, `branch()`, `merge(_:)` and the replay stay untouched. That keeps this task off
  lines that other plan areas and stage 3 (R2: `branch()`'s init arguments) edit.
- Rejected: replacing the map with `[PeerId: Set<MessageId.Namespace>]`. Cleaner, but it rewrites `merge(_:)`, both
  initializers' signatures and the replay loop in StateReplay.swift, which would need a merge pin and collide with
  stage 3's restructuring of the mutable state. Leave that shape change to stage 3.
- `pts` stays used at both other call sites (`ChannelPolling.swift` `:541-542`/`:555`, `SyncResolve.swift` `:958`), so
  no unused-variable warning appears under `-warnings-as-errors`.
- No pin: the value was never read, so no observable behaviour depends on it; the replay's use of the keys is
  untouched.

## Edits

`tasks-D.json` entry `D2`, 6 replacements:

1. `AccountIntermediateState.swift`, the struct becomes:
```swift
/// A namespace of a peer that gets a hole above its stored top message when the state is replayed
/// (`namespacesWithHolesFromPreviousState`, read by the replay in StateReplay.swift, which uses only the
/// key). It carries nothing: the channel pts it used to hold was written and merged but never read.
struct HoleFromPreviousState {
    func mergedWith(_ other: HoleFromPreviousState) -> HoleFromPreviousState {
        return self
    }
}
```
2. Same file: `mutating func setNeedsHoleFromPreviousState(peerId: PeerId, namespace: MessageId.Namespace) {`
   (parameter `validateChannelPts: Int32?` removed).
3. Same file, in that function: `let namespaceState = HoleFromPreviousState()`.
4. `ChannelPolling.swift` `resetChannels`: the five lines `var channelPts: Int32?` ... `validateChannelPts: channelPts)`
   become `updatedState.setNeedsHoleFromPreviousState(peerId: id.peerId, namespace: id.namespace)`.
5. `ChannelPolling.swift` `pollChannel` (`channelDifferenceTooLong`):
   `updatedState.setNeedsHoleFromPreviousState(peerId: peer.peerId, namespace: Namespaces.Message.Cloud)`.
6. `SyncResolve.swift`:
   `updatedState.setNeedsHoleFromPreviousState(peerId: peerId, namespace: Namespaces.Message.Cloud)`.

## Tests

None added. The suite is the check (`ChannelSyncCharacterizationTests` drives `resetChannels`, the difference path and
the bot-user chat-info path through these call sites):

```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D2 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D2 --tests   # 0 test edits
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . D2 --prod
git grep -nw validateChannelPts -- submodules    # expect no output (-w: StateReplay's invalidateChannelPts is another name)
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green, same count
```

There is no RED step.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 441 tests and `//submodules/Postbox:PostboxTests` 193 (441 and 193 at HEAD 2ffe3d39aa).

+0 tests. TelegramCoreTests stays 441.

## Risks

- A missed call site is a compile error, not a behaviour change; `swiftc -parse` will not catch it, the `git grep -nw`
  above and the test build will.
- An empty struct with a no-op `mergedWith` is a deliberate leftover so this task does not reshape the mutable
  state; record it for stage 3, which owns that shape.

## Commit message

```
TelegramCore: drop the write-only HoleFromPreviousState.validateChannelPts

Every producer wrote a channel pts into HoleFromPreviousState and merge
kept the larger one, but the replay reads only which peer namespaces
need a hole above their stored top. The field, the parameter of
setNeedsHoleFromPreviousState and the local that computed it in
resetChannels go; the empty value type stays so the mutable state's
shape is left to stage 3. No behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
