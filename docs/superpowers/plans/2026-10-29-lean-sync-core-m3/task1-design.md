# M3 Task 1: the channel domain's design

Written before the code, so the decisions survive between sessions. Refines the plan's decision 2.

## A composite core, the account machine unchanged

`SyncCore.Account.State` and its `step` stay as they are, with their proofs (thousands of lines case on `Input` and
`Effect`). A new machine `SyncCore.Channels.State` holds the channels; `SyncCore.Sync` holds both and routes (`SyncCore.Core` is
taken: it is the `Handle`):

```lean
structure Core (H : Type) where
  account : Account.State H
  channels : Channels.State H

inductive Input (H : Type) where
  | account (input : Account.Input H)
  | channels (input : Channels.Input H)

inductive Effect (H : Type) where
  | account (effect : Account.Effect H)
  | channels (effect : Channels.Effect H)
```

Tokens stay disjoint: the channel machine draws from its own counter and the effect's tag names the domain (the host
keeps two in-flight tables). Status needs no combining: the account machine already stays `catchingUp` while the
coordinator's context runs (`chainEnded … true` → `.awaiting`). The host's coordinator, on the core path, feeds the
difference's channels to the channel machine (`resetAsked ids true`) and, at its `resetsSettled`, ends the context
(`channelResetsEnded`) as today. The account machine and its proofs are untouched.

**Ruling (cross-domain atomicity):** today a pushed container that mixes account and channel updates commits in one
transaction. In M3 each domain commits its own part with its own guard (spec section 4: "a write plan guards each
channel state it moves"), the account's part through the account machine as today and each channel's through the
channel machine. Each domain stays consistent; the parts are no longer one transaction. Cost if wrong: a reader between
the two commits sees a container's account part without its channel part for one transaction's time (no state is
lost or doubled; each part is idempotent under its guard).

## The channel machine

Per channel (`ChannelId`), independent of every other (the proofs are per domain):

```lean
structure ChannelState where
  pts : Nat

structure Channel (H : Type) where
  stored : Option ChannelState      -- as the store holds it (launched / storeChanged / commits)
  invalidated : Option Nat          -- a reset this channel still owes (the persisted `invalidatedChannels` record)
  running : Option (Running H)      -- one request or commit at a time per channel
  wantPoll : Bool                   -- a poll asked for while something ran
  wantReset : Bool
  watchers : Nat                    -- views watching it (view polls run while > 0)
  timeout : Nat                     -- the last answer's `timeout ?? 30` s
  excluded : Bool                   -- CHANNEL_PRIVATE / CHANNEL_INVALID until sighted again
  failures : Nat
```

Rows (today's, `docs/state-sync.md` "Channels", unless a ruling says otherwise):

- **Pushed spans** (`pushed channel spans`): sequenced with `SequenceSpan` against `stored.pts`; the applying prefix
  commits (guard: the stored state); a gap or an unknown state asks for a poll; `channelTooLong hint` asks for one
  unless `stored.pts ≥ hint`.
- **Poll** (`getChannelDifference pts limit`): `difference pts' final timeout` commits (guard), then a non-final one
  polls again (**ruling C4**); `tooLong dialogPts` commits pts := dialogPts, `invalidated := dialogPts` (the host
  writes the hole, the top message, read state; invariant 29); without a dialog pts it polls again (**ruling C8**).
- **Reset** (`getPeerDialogs`): asked for by the account's difference (`resetChannels ids`, fed by the host when the
  difference commits) and by an owed `invalidated` at launch; commits the dialog's state with the guard; clears
  `invalidated` only in that commit (**ruling: a reset is never abandoned**).
- **Failures**: `failed` retries with the account's curve (`retryDelay`), per channel, holding nothing else (**ruling:
  the unbounded retry inside a batch is gone**); `unavailable` (CHANNEL_PRIVATE/INVALID) sets `excluded`, cancels wants
  and view polls; a later `sighted` lifts it (**ruling: exclusion, spec 7**).
- **View polls**: `watched`/`unwatched` count watchers; with watchers and nothing running, a timer of 1 s first, then
  `timeout` s, asks for a poll; unwatch to zero cancels the timer.
- **Rejected commit**: the stored state becomes what the store holds, and the channel polls again.
- **The extension's policy**: the same rows; it never asks for an account reset (a channel's tooLong is the channel's
  own, not the account's); no view polls.

## Settled while writing it (scratch, 60 `#guard`s green)

- **Pushes while a channel is busy are held**, then sequenced against the state its commit wrote (not dropped, unlike
  the account's Q5). An idle channel takes the push snapshot's state as its stored state (every commit of the core
  has ended; another writer may have moved it); a busy one keeps its own.
- **A reset's dialog keeps `invalidatedPts`** (`StateReplay+StateAdvance`: `updateChannelState` keeps it); a too-long
  answer sets it to the dialog's pts.
- **Ruling C9 (new): a `getPeerDialogs` answer without a dialog with a pts excludes the channel**, as CHANNEL_PRIVATE
  does (today the coordinator swallows it and clears the record). Retrying would poll a channel the account left
  forever; exclusion ends on the next sighting.
- **The view timer restarts after every poll of the channel**, not only view polls: one request per `timeout` while
  watched, whoever asked.
- **An answer at the sent pts writes nothing**; a partial one continues only if it moved the pts (no loop on a server
  that answers `final = false` without progress).
- `synchronizedUntilMessageId` stays the history's (hole fills); the core's `ChannelState` is pts and
  `invalidatedPts`.
- The three per-machine theorems (well-formedness, unknown tokens, fresh tokens) move to Task 3 with the other
  per-domain proofs; Task 1 keeps the account's proofs green.

## Settled by the world (Task 2)

- **A poll or a reset reads the channel's stored state first** (`readState` → `stateRead`, one row), as the account's
  poll reads its inputs, and asks from it and guards by it. Without it the cached state went stale under the account
  reset's channel writes (the second writer) and under a commit result that reached the core after a later write,
  and a channel polled for ever from a pts the store did not hold (world seeds 8845, 4783). The cache only seeds a
  push's guard, which rejects when stale.
- **`storeChanged` takes the store's state and polls** (decision 4: a channel moved by another writer polls), also
  while the channel is busy (after what runs). The account reset's host feeds it for every channel it wrote.
- **Sightings:** a pushed update and an opened chat lift an exclusion (and poll), as `sighted` does: a stale
  CHANNEL_PRIVATE answer to a request sent while the account had left otherwise excluded a member channel for good.
- **`opened`** (a chat opened on the channel): one poll. It is what brings up to date a channel whose delivered pushes
  died with a killed core, which nothing else names again (the truth oracle's `converge()` opens every channel the same
  way).

## Order of work

1. `Channels/Types.lean`, `Channels/Step.lean`, `Core.lean` (composite) in scratch, with `#guard`s per row
   (`SyncCore/Tests/ChannelTests.lean`), mirroring `ChannelSyncCharacterizationTests`.
2. `Proofs/Channels/Step.lean`: well-formedness, unknown tokens ignored, fresh tokens (the account machine's three
   theorems, per channel).
3. Port into the worktree when the baseline is done; `SyncCoreProofsCheck` and the Lean tests green; commit.
