import SyncCore.Writes.Types
import SyncCore.History.Boundary

/-!
The account reset's write of one chat as a linked write (phase C4b.2a, Task 4): what `writeAccountReset`
(`ResetState.swift`) writes to one chat's history, today in batch-wide passes whose writes are each keyed by the chat, so
the chats commute (the plan's Q1). The passes, per chat: the reset's hole in every space from 1 and a confirming chat's
anchor dropped (pass 1, `holes`); the dialog's top stored (`tops`); the ghost tail deleted and the holes from the top up
closed (`tail`); the anchor (`anchor`). The host applies each part in its pass. Proved against the model's
`HStore.resetChat` in `Proofs/Writes/Reset.lean`.
-/

namespace SyncCore.Writes

open SyncCore.Index (Space)
open SyncCore.History (topId)

/-- What the reset reads of one chat's history before its first write (inside the reset's transaction, the plan's Q2). -/
structure ResetView where
  /-- The anchor (`historyAnchorId`). -/
  anchor : Option Nat
  /-- The newest stored id (`getTopPeerMessageIndex`), none when nothing is stored. -/
  newest : Option Nat
  /-- The ids stored above the dialog's top (`storedCloudMessagesAboveTopMessages`; every stored id for a dialog with no
  top), none for a chat the answer does not list. -/
  above : List Nat
  deriving DecidableEq, Repr, Inhabited

/-- How the reset meets the chat: the answer's dialog (`top` its top message, 0 for none; `tops` the tops the reset stores
for it, its answers' tops without one deleted while they were in flight, `fetchedMessagesWithoutRecentDeletions`) against
the store. -/
inductive ResetArgs where
  /-- No dialog in the answer (a channel's also: one with no top at or past its answer). `confirms`: a private chat or
  basic group, whose anchor the reset drops. -/
  | unlisted (confirms : Bool)
  /-- A listed private chat or basic group; `past`: the account's stored pts is past the reset's (another writer moved
  it, the core path keeps it). -/
  | chat (top : Nat) (tops : List Nat) (past : Bool)
  /-- A channel whose stored pts is past its answer's: its tops stored, its anchor kept. -/
  | channelPast (top : Nat) (tops : List Nat)
  /-- A channel at its answer's pts: its tops stored, the holes from the highest up closed when nothing is stored above
  it, an anchor above it brought down to it. -/
  | channelAt (top : Nat) (tops : List Nat)
  /-- A channel whose pts the reset moves (a pts jump) or first writes (`fresh`; `storedAny`: it stored messages before):
  its tops stored, the dialog's top its anchor, the holes from the highest stored top up closed when nothing is stored
  above it, what it stores unverified (a moved one always, a fresh one when it stored any). -/
  | channelMoved (top : Nat) (tops : List Nat) (fresh storedAny : Bool)
  /-- A moved or stateless channel whose dialog lists no top: no anchor, what it stores unverified. -/
  | channelNoTop
  deriving DecidableEq, Repr, Inhabited

/-- The reset's write of one chat, by the pass the host applies each part in (`writeAccountReset`'s order): the holes
and a confirming chat's anchor dropped; the tops' stores; the ghost tail and a confirming chat's close; the anchors (a
confirming chat's, then, in the channels' pts loop, a channel's); a channel's close (`clearHolesAboveStoredTops`). -/
structure ResetWrite where
  holes : List L1Call
  tops : List L1Call
  tail : List L1Call
  anchor : List L1Call
  close : List L1Call
  deriving DecidableEq, Repr, Inhabited

def ResetWrite.all (w : ResetWrite) : List L1Call := w.holes ++ w.tops ++ w.tail ++ w.anchor ++ w.close

/-- The highest of a chat's stored tops, which its close starts at (`clearHolesAboveStoredTops`' `tops`). -/
def highest (tops : List Nat) : Option Nat := tops.foldl (fun acc t => some (max (acc.getD t) t)) none

/-- A channel's close (`clearHolesAboveStoredTops`): the holes from its highest stored top up, when nothing is stored
above it (the top the newest stored id once stored: a channel deletes nothing), and at its answer an anchor above that
top brought down to it. Where the anchor was below the top, or there was none, the top's store closed them already
(`.UpperHistoryBlock`), and no anchor is above it: nothing is left to write. -/
def channelClose (v : ResetView) (tops : List Nat) (lower : Bool) : List L1Call :=
  match highest tops with
  | some t =>
    if v.newest.all (· ≤ t) && v.anchor.any (t ≤ ·) then
      [.closeRange ⟨0, 0, 0⟩ t topId] ++ (if lower && v.anchor.any (t < ·) then [.setAnchor t] else [])
    else []
  | none => []

/-- The reset's write of one chat.

- Every chat: the hole in every space from 1 (`addHoleInEverySpace`, a thread's above its fill mark). A confirming chat's
  anchor dropped (R4: the account's pts jumps).
- A confirming chat not past the answer: its tops stored as a dialog's top (`.UpperHistoryBlock`), what is stored above
  its top deleted as received deletions (the ghost tail), then the holes from its highest stored top up closed (its
  store cleared none while the tail was stored), the anchor at that top, at the dialog's when none is stored. With no
  top, everything it stores deleted and no anchor.
- A confirming chat past the answer: its tops stored `.Random` (that writer may have deleted one since; its next fill
  confirms it), nothing deleted, the anchor at the higher of its newest stored id and its top (none with no top and
  nothing stored).
- A channel: its tops stored as a dialog's top; past its answer nothing else. At its answer the close
  (`channelClose`). Moved or fresh, the dialog's top its anchor first (`setHistoryAnchorForPtsJump`, whose hole below
  the top the reset's hole from 1 already covers, or the fresh state's), then the close. -/
def writeResetChat (v : ResetView) : ResetArgs → ResetWrite
  | .unlisted confirms =>
    { holes := [.addHoleEverywhere 1 topId] ++ (if confirms then [.dropAnchor] else []), tops := [], tail := [],
      anchor := [], close := [] }
  | .chat top tops past =>
    let holes := [L1Call.addHoleEverywhere 1 topId, .dropAnchor]
    if past then
      { holes, tops := if tops.isEmpty then [] else [.storeRandom tops], tail := [], close := [],
        anchor := match v.newest.max (highest tops), top with
          | some n, t => [.setAnchor (max n t)]
          | none, 0 => []
          | none, t => [.setAnchor t] }
    else
      { holes, tops := if tops.isEmpty then [] else [.storeUpper tops], close := [],
        tail := if v.above.isEmpty then []
          else [.deleteAsReceived v.above] ++ ((highest tops).map fun t => .closeRange ⟨0, 0, 0⟩ t topId).toList,
        anchor := if top != 0 then [.setAnchor ((highest tops).getD top)] else [] }
  | .channelPast _ tops =>
    { holes := [.addHoleEverywhere 1 topId], tops := if tops.isEmpty then [] else [.storeUpper tops], tail := [],
      anchor := [], close := [] }
  | .channelAt _ tops =>
    { holes := [.addHoleEverywhere 1 topId], tops := if tops.isEmpty then [] else [.storeUpper tops], tail := [],
      anchor := [], close := channelClose v tops true }
  | .channelMoved top tops fresh storedAny =>
    { holes := [.addHoleEverywhere 1 topId], tops := if tops.isEmpty then [] else [.storeUpper tops], tail := [],
      anchor := [.setAnchor top],
      close := channelClose v tops false ++ (if !fresh || storedAny then [.markUnverifiedAll] else []) }
  | .channelNoTop =>
    { holes := [.addHoleEverywhere 1 topId, .dropAnchor], tops := [], tail := [], anchor := [.markUnverifiedAll],
      close := [] }

end SyncCore.Writes
