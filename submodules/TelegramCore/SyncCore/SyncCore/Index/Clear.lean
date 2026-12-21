import SyncCore.Index.Holes

/-!
The clears (phase C4a.2, Task 11): the interactive clear of a whole chat (`clearHistoryToTop`, under the `deleteHistory`
law) and the claim-less clears of a whole chat or a thread (`clearHistory`), as primitives over what each reads. Proved
against the model's `HStore.clearTo`, `clearChat` and `clearThread` in `Proofs/Index/Clear.lean`.
-/

namespace SyncCore.Index

open SyncCore.History (listMin listMax topId)

/-- The interactive clear to `top`, the chat's newest server id (`clearHistoryToTop`): every message the chat holds
deleted, every fill mark dropped; from top 1, `[1, top]` out of the main history, every tag and every space written down
but a custom tag's, and the anchor at `top` unless above it already (Postbox's `guard top >= 1`). -/
def decideClearTo (v : ClearView) (top : Nat) : List Prim :=
  if top = 0 then [Prim.noteCleared, Prim.dropMarks 0]
  else [Prim.noteCleared, Prim.removeEverywhere 1 top, Prim.removeWritten 1 top, Prim.dropMarks 0,
    Prim.setAnchor (max (v.anchor.getD 0) top)]

/-- A claim-less clear (`clearHistory`). Of a whole chat (`thread` 0): every fill mark dropped, then `[1, hi]` holed in
every space (`everyHoles`; `hi` the higher of the anchor and the newest id it deletes, within the host's `Int32`s; the
threads' own spaces from 1, their marks gone), then its messages deleted; nothing is holed when `hi` is 0, each hole
being a fan-out's. Of a thread: its fill mark dropped, `[lo, hi]` of the ids it deletes (`v.items`) holed in each space
each of them lay in (`addHoleBelow`'s fan-out), then they are deleted. The anchor stays. -/
def decideClear (v : ClearView) (thread : Nat) : List Prim :=
  if thread = 0 then
    let hi := min topId (max (v.anchor.getD 0) (v.newest.getD 0))
    Prim.dropMarks 0 :: everyHoles (v.threads.map fun t => { t with mark := 0 }) 1 hi ++ [Prim.noteCleared]
  else
    let ids := v.items.map (·.id)
    match listMin ids, listMax ids with
    | some lo, some hi =>
      Prim.dropMarks thread :: v.items.flatMap (fun i =>
        ((⟨0, 0, 0⟩ : Space) :: i.otherSpaces).map fun sp => Prim.add sp (max 1 lo) (min topId hi)) ++
        ids.map Prim.noteDeleted
    | _, _ => [Prim.dropMarks thread]

end SyncCore.Index
