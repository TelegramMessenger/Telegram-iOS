import SyncCore.Index.Store

/-!
The anchor's writes (phase C4a.2, Task 10): the derived anchor's raise on its own (Postbox's
`raiseMessageHistoryAnchor`, which every store, removal and anchor write ends with), the anchor's write with its raise
(`setMessageHistoryAnchor`: a dialog's first anchor, `setHistoryAnchorFromDialogTop`) and a channel thread's fill mark
(`raiseMessageHistoryThreadFillMark`), as primitives over what each reads. Proved against the model's `HStore.raised`,
`HStore.writeAnchor` and `HStore.raiseMark` in `Proofs/Index/Anchor.lean`.
-/

namespace SyncCore.Index

/-- `holes` without `[a, b]` (the model's `subtractRange`). -/
def withoutRange (holes : List (Nat × Nat)) (a b : Nat) : List (Nat × Nat) :=
  holes.flatMap fun h =>
    if h.2 < a || b < h.1 then [h]
    else (if h.1 < a then [(h.1, a - 1)] else []) ++ (if b < h.2 then [(b + 1, h.2)] else [])

/-- `[lo, hi]` without what `parts` covers (the model's `uncovered`). -/
def notCovered (parts : List (Nat × Nat)) (lo hi : Nat) : List (Nat × Nat) :=
  parts.foldl (fun acc h => withoutRange acc h.1 h.2) (if lo ≤ hi then [(lo, hi)] else [])

/-- The derived anchor's raise on its own (`raiseMessageHistoryAnchor`): to just below the lowest holed id above the
anchor, at most to the newest stored id; nothing when it does not rise. -/
def decideRaise (v : AnchorView) : List Prim :=
  (raise v.anchor v.newest v.lowestAbove).toList.map Prim.setAnchor

/-- The anchor `a` written, then raised as every write is (`setMessageHistoryAnchor`): `v.lowestAbove` is read above
`a`. The write itself is the caller's claim (a dialog's top, `setHistoryAnchorFromDialogTop`, which adds its holes in
every space before it). -/
def decideAnchor (v : AnchorView) (a : Nat) : List Prim :=
  Prim.setAnchor a :: (raise (some a) v.newest v.lowestAbove).toList.map Prim.setAnchor

/-- A channel thread's fill mark raised to `top`, the fill's newest id (`raiseMessageHistoryThreadFillMark`, after
`raiseHistoryThreadFillMark`'s guard): when it lies above the thread's floor (the higher of its mark and the anchor), at
most the top of what the close took, and every id from just above the floor to it was closed or lies under a hole of
the thread; else nothing (a mark is never lowered). -/
def decideMark (v : MarkView) (thread top : Nat) : List Prim :=
  let floor := max v.mark (v.anchor.getD 0)
  if floor < top && v.closed.any (fun p => decide (top ≤ p.2)) && notCovered (v.closed ++ v.holes) (floor + 1) top == []
  then [Prim.setMark thread top]
  else []

end SyncCore.Index
