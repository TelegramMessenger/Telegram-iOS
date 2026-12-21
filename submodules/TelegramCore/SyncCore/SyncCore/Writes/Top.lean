import SyncCore.Writes.Types
import SyncCore.History.Boundary

/-!
A dialog's top as a linked write (phase C4b.1, Task 5): what a chat-list page (the pinned chats', a folder's, the reset's
first page) writes to one chat's history for its top message, today `writeFetchedChatListPage`'s top store, its hole over
a confirming chat's ids stored above the top (`Holes.swift`) and the anchor a dialog gives
(`setFirstHistoryAnchorsFromDialogTops`, `setNewChannelStateFromDialogTop`). Proved against the model's
`HStore.dialogTopAll` in `Proofs/Writes/Top.lean`.
-/

namespace SyncCore.Writes

open SyncCore.Index (Space)
open SyncCore.History (topId)

/-- What a dialog's top reads of its chat's history before any write (inside the page's transaction). -/
structure TopView where
  /-- The anchor (`getMessageHistoryAnchor`), read before the channel's state is written (a channel's anchor is the
  higher of Postbox's and the state's mirror). -/
  anchor : Option Nat
  /-- The lowest id stored above the top (a confirming chat's ids waiting for their next fill; `getTopPeerMessageIndex`
  says whether there is any), none when nothing is stored above it. -/
  lowestAbove : Option Nat
  deriving DecidableEq, Repr, Inhabited

/-- The dialog's facts: its top id, whether the chat's fills confirm (a private chat or a basic group), and whether the
page writes the channel's state (a channel without one). -/
structure TopArgs where
  top : Nat
  confirms : Bool
  newState : Bool
  deriving DecidableEq, Repr, Inhabited

/-- Whether the dialog gives the chat its anchor (the model's `HStore.topTakesAnchor`): a chat without one takes the top,
but a confirming chat keeping ids stored above it and a channel with a state; a channel taking its new state raises an
anchor below the top to it and keeps one at or above it. -/
def takesAnchor (v : TopView) (a : TopArgs) : Bool :=
  match v.anchor with
  | some x => !a.confirms && a.newState && decide (x < a.top)
  | none => if a.confirms then v.lowestAbove.isNone else a.newState

/-- A dialog's top's moves: the top stored as `.UpperHistoryBlock`; on a confirming chat with ids stored above it, a hole
from the lowest of them up in the main history and every tag, for its next fill to confirm them; where the chat takes the
top as its anchor, the ids between the anchor it had (0 without one) and the top holed in every space, and the anchor
written. -/
def writeDialogTop (v : TopView) (a : TopArgs) : List L1Call :=
  [L1Call.storeUpper [a.top]] ++
    (if a.confirms then (v.lowestAbove.map fun lo => L1Call.addHole ⟨0, 0, 0⟩ lo topId).toList else []) ++
    (if takesAnchor v a then [L1Call.addHoleEverywhere (v.anchor.getD 0 + 1) (a.top - 1), L1Call.setAnchor a.top]
     else [])

end SyncCore.Writes
