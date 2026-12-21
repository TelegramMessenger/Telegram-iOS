import SyncCore.Writes.Types
import SyncCore.History.Boundary

/-!
A channel's previous-state write (phase C4b.2a, Q3): what the replay writes after a too-long answer's or a dialogs
reset's stores (`StateReplay+Finalize.swift`: `addHolesFromPreviousState`, `applySynchronizedUntilRaises`,
`applyForumTopicListResets`). The batch's stores (the answer's messages `.Random`, its top `.UpperHistoryBlock`) stay
the replay's own, each one C4a decision; this is what follows them, in the finalize's order: the hole in every space
from where the prepass read it starts to just below the top, the pinned tag's from 1, the anchor raised to the top,
and each stored topic holed from its top valid range's start, which the host reads as each topic's turn comes
(`topicReset`).
-/

namespace SyncCore.Writes

open SyncCore.History (topId)

/-- What the previous-state write reads: where the prepass started the hole (the anchor + 1 before the batch, 1
without one) and the anchor when the finalize runs (after the batch's stores). -/
structure PrevView where
  start : Nat
  anchor : Option Nat
  deriving DecidableEq, Repr, Inhabited

/-- The pinned tag's space (`MessageTags.pinned`). -/
def pinnedIndexSpace : SyncCore.Index.Space := ⟨0, 1024, 0⟩

/-- The previous-state hole's top: just below the answer's top, the end without one (`top` 0). -/
def prevHoleTop (top : Nat) : Nat := if top == 0 then topId else min (top - 1) topId

/-- The previous-state write of a channel whose answer's top is `top` (0: none): the hole in every space and the
pinned tag's from 1 when the hole is not empty, then the anchor raised to the top, never lowered. -/
def writePreviousState (v : PrevView) (top : Nat) : List L1Call :=
  let hi := prevHoleTop top
  (if v.start ≤ hi then [.addHoleEverywhere v.start hi, .addHole pinnedIndexSpace 1 hi] else []) ++
    (if top != 0 && v.anchor.all (· < top) then [.setAnchor top] else [])

/-- A stored topic's holes in a topic list reset (`applyForumTopicListResets`): from `lower`, its top valid range's
start as the host reads it when the topic's turn comes (1 at least), up, in its own space and each of its tags'. -/
def topicReset (tagSpaces : List Nat) (th lower : Nat) : List L1Call :=
  let lo := max 1 lower
  .addHole ⟨th, 0, 0⟩ lo topId :: tagSpaces.map fun tag => .addHole ⟨th, tag, 0⟩ lo topId

end SyncCore.Writes
