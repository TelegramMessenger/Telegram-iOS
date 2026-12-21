import SyncCore.Index.Types
import SyncCore.History.Boundary

/-!
The out-of-order store's decision (phase C4a, Task 4): what Postbox's `addMessages(…, .Random)` writes to a chat's index,
as primitives over the view it reads before the batch's rows (`storeKeepingHistoryAnchor`): the derived anchor's raise
before the store, R2 below each message the chat did not hold, its row, and the raise after. Proved against the model's
`HStore.storeRandom` in `Proofs/Index/Random.lean`. Then in-order delivery's (`Proofs/Index/InOrder.lean`), a dialog's
top's (`.UpperHistoryBlock`, `Proofs/Index/Upper.lean`) and a fill's page's (`.Fill`, `Proofs/Index/Fill.lean`; C4a.2,
Task 9).
-/

namespace SyncCore.Index

open SyncCore.History (listMin listMax topId)

/-- The larger of two optional ids, either when the other is none. -/
def optMax : Option Nat → Option Nat → Option Nat
  | some a, some b => some (max a b)
  | some a, none => some a
  | none, b => b

/-- The derived anchor's raise (Postbox's `raiseMessageHistoryAnchor`, the model's `HStore.raised`): an anchor `a` with
a newest stored id `n` rises to just below the lowest holed id above it, at most to `n`. None when it does not rise, and
without an anchor or a stored id. -/
def raise (anchor newest lowest : Option Nat) : Option Nat :=
  match anchor, newest with
  | some a, some n =>
    let r := (lowest.map fun l => min n (l - 1)).getD n
    if a < r then some r else none
  | _, _ => none

/-- An item's threads as (thread, custom) (the model's `MsgSpaces.threads`): its thread, then each custom tag's in the
whole chat and in its thread. -/
def Item.threadRefs (i : Item) : List (Nat × Nat) :=
  (if i.thread = 0 then [] else [(i.thread, 0)]) ++
    i.custom.flatMap fun c => (0, c + 1) :: (if i.thread = 0 then [] else [(i.thread, c + 1)])

/-- An item's spaces beside the main history, in the order the model's `MsgSpaces.spaces` lists them: each of its
threads' own space and that thread's spaces of its tags (its thread, then its custom tags'), then its tags'. -/
def Item.otherSpaces (i : Item) : List Space :=
  (i.threadRefs.flatMap fun r => (⟨r.1, 0, r.2⟩ : Space) :: i.tags.map fun t => (⟨r.1, t, r.2⟩ : Space)) ++
    i.tags.map fun t => (⟨0, t, 0⟩ : Space)

/-- The items a batch stores anew: neither held before it nor earlier in it (`seen`; Postbox's `preexisting`). -/
def newItems (seen : List Nat) : List Item → List Item
  | [] => []
  | i :: rest => if i.stored || seen.contains i.id then newItems seen rest else i :: newItems (i.id :: seen) rest

/-- R2 below an item stored anew, from just above the anchor `a` (Postbox's `addHoleBelow`; the model's
`storeOutAllFresh`): its main hole and its row, then a hole in each of its other spaces. An empty range is emitted too:
the applier writes nothing for it. -/
def Item.r2 (i : Item) (a : Nat) : List Prim :=
  Prim.add ⟨0, 0, 0⟩ (a + 1) (i.id - 1) :: Prim.noteStored i.id ::
    i.otherSpaces.map fun sp => Prim.add sp (a + 1) (i.id - 1)

/-- Whether R2 below one of `items` holes anything in the main history above the anchor `a`: then the lowest holed id
above `a` is `a + 1`, and the anchor does not rise past it. -/
def holesAbove (a : Nat) (items : List Item) : Bool := items.any fun i => a + 1 ≤ i.id - 1

/-- `addMessages(…, .Random)`'s writes: the derived anchor's raise before the store, then for each message the chat did
not hold (nor stored earlier in the batch) R2 below it from just above the (raised) anchor and its row, then the raise
after: none when R2 holed above the anchor, else from the newest id after the batch below the same lowest hole. -/
def decideRandom (v : StoreView) : List Prim :=
  let pre := raise v.anchor v.newest v.lowestAboveAnchor
  let a := pre.or v.anchor
  let fresh := newItems [] v.items
  let post := if holesAbove (a.getD 0) fresh then none
    else raise a (optMax v.newest (listMax (fresh.map (·.id)))) v.lowestAboveAnchor
  pre.toList.map Prim.setAnchor ++ fresh.flatMap (fun i => i.r2 (a.getD 0)) ++ post.toList.map Prim.setAnchor

/-- The thread of each space an item lies in beside the main history, as (thread, custom) (the model's
`(MsgSpaces.spaces).filterMap (·.1)`): each of its threads once for its own space and once for each of the thread's
spaces of its tags. -/
def Item.threadOccurrences (i : Item) : List (Nat × Nat) :=
  i.threadRefs.flatMap fun r => r :: i.tags.map fun _ => r

/-- `[lo, hi]` holed in the main history and every tag, then in each of `threads` (those the store writes down): its own
space from just above its fill mark, its seeded tag spaces over the whole range (the model's `addIn` of the main history
then `addOthersEvery`; Postbox's `addHoleInEverySpace`). -/
def everyHoles (threads : List ThreadMark) (lo hi : Nat) : List Prim :=
  Prim.addEverywhere lo hi :: threads.flatMap fun t =>
    [Prim.add ⟨t.thread, 0, t.custom⟩ (max lo (t.mark + 1)) hi, Prim.addThreadTags t.thread t.custom lo hi]

/-- In-order delivery's writes below and over the batch `[lo, hi]` from the anchor `a` (the model's `deliverInOrder`
and `deliverOthers`): with an anchor below `hi` the holes in `(a, hi]` go from the main history, every tag and each
delivered message's thread (once for each of its spaces there); at or above `hi` nothing; without an anchor R1's hole
`[1, lo − 1]` in the main history and every tag, and in each thread the store writes down its own space's from above
its fill mark and its seeded tag spaces' from 1. -/
def inOrderHoles (v : StoreView) (a : Option Nat) (lo hi : Nat) : List Prim :=
  match a with
  | some a' =>
    if a' < hi then
      Prim.removeEverywhere (a' + 1) hi ::
        (v.items.flatMap Item.threadOccurrences).map fun r => Prim.removeThreadEverywhere r.1 r.2 (a' + 1) hi
    else []
  | none => everyHoles v.threads 1 (lo - 1)

/-- Whether in-order delivery clears the holes from the batch's newest `hi` up (Postbox's `clearHolesAbove`): for a
batch above the anchor `a` (or without one), when nothing stored before it lies above `hi`. -/
def inOrderClears (a : Option Nat) (newest : Option Nat) (hi : Nat) : Bool :=
  (match a with
   | some a' => decide (a' < hi)
   | none => true) && newest.all (· ≤ hi)

/-- `addMessages(…, .InOrder)`'s writes (Postbox's `storeKeepingHistoryAnchor`; the model's `HStore.deliverAll`): the
derived anchor's raise before the store; the batch's holes (`inOrderHoles`); a row for every message the chat did not
hold before the batch; the anchor at the batch's newest, never lowered; the holes from it up cleared when nothing stored
lies above it (`inOrderClears`); the raise after: none after a clear (nothing lies above the new anchor), else below
the lowest hole above the anchor, the batch's (`lowestAboveBatch`) when the anchor moved to it. An empty batch writes the
pre-raise alone. -/
def decideInOrder (v : StoreView) : List Prim :=
  let pre := raise v.anchor v.newest v.lowestAboveAnchor
  let a := pre.or v.anchor
  match listMin (v.items.map (·.id)), listMax (v.items.map (·.id)) with
  | some lo, some hi =>
    let fresh := (v.items.filter fun i => !i.stored).map (·.id)
    let anchor' := max (a.getD 0) hi
    let clears := inOrderClears a v.newest hi
    let lowest := match a with
      | some a' => if a' < hi then v.lowestAboveBatch else v.lowestAboveAnchor
      | none => v.lowestAboveBatch
    let post := if clears then none else raise (some anchor') (optMax v.newest (listMax fresh)) lowest
    pre.toList.map Prim.setAnchor ++ inOrderHoles v a lo hi ++ fresh.map Prim.noteStored ++ [Prim.setAnchor anchor'] ++
      (if clears then [Prim.removeEverywhere hi topId] else []) ++ post.toList.map Prim.setAnchor
  | _, _ => pre.toList.map Prim.setAnchor

/-- `addMessages(…, .UpperHistoryBlock)`'s writes (a dialog's top; Postbox's `storeKeepingHistoryAnchor`; the model's
`HStore.storeUpper`): the derived anchor's raise before the store; for each message the chat did not hold (nor stored
earlier in the batch) R2 below it from just above the (raised) anchor and its row, as `.Random`; the main history's and
every tag's holes from the batch's newest `hi` up cleared when it lies above the anchor and nothing stored before it
lies above it (`inOrderClears`); the raise after: none when R2 holed above the anchor, else below the lowest hole above
the anchor the clear left: one in `[hi, topId]` it took, one above `topId` it did not (a stored id is at most `hi`, so a
hole the clear took could only have stopped the raise at the newest). An empty batch writes the pre-raise alone. -/
def decideUpper (v : StoreView) : List Prim :=
  let pre := raise v.anchor v.newest v.lowestAboveAnchor
  let a := pre.or v.anchor
  let fresh := newItems [] v.items
  match listMax (v.items.map (·.id)) with
  | some hi =>
    let clears := inOrderClears a v.newest hi
    let lowest := if clears then v.lowestAboveAnchor.filter (fun l => l < hi || topId < l) else v.lowestAboveAnchor
    let post := if holesAbove (a.getD 0) fresh then none
      else raise a (optMax v.newest (listMax (fresh.map (·.id)))) lowest
    pre.toList.map Prim.setAnchor ++ fresh.flatMap (fun i => i.r2 (a.getD 0)) ++
      (if clears then [Prim.removeEverywhere hi topId] else []) ++ post.toList.map Prim.setAnchor
  | none => pre.toList.map Prim.setAnchor

/-- Where a page proves its own space from (the model's `provenFrom`): the start of the range the fill closes when the
page, of highest id `h`, reaches it; else the page's lowest id (a confirming chat's plan, cut just above a candidate). -/
def pageProvenFrom (ids : List Nat) (closed : Nat × Nat) (h : Nat) : Nat :=
  if closed.1 ≤ h then closed.1 else (listMin ids).getD h

/-- `addMessages(…, .Fill)`'s writes (a history fill's page; Postbox's `storeKeepingHistoryAnchor`; the model's
`HStore.storePageIn`): the derived anchor's raise before the store; a row for every message of the page the chat did not
hold; each such message above the anchor's next id holes `[a + 1, upper]` in each of its spaces but the fill's own
(`addHoleBelow(skipping:)`; `upper` the range's start − 1 for a main fill, the message's id − 1 otherwise); the fill's own
space holed between its floor and where the page proves it from (`holeFillSpaceBelowPage`: a main fill from above the
higher of the anchor and the newest stored id, any other from above the highest of the anchor, the space's newest and a
thread's mark; written by name, a thread's tag space seeded); the raise after. An empty page writes its own space's empty
range all the same, as the model does. -/
def decideFill (v : FillView) : List Prim :=
  let pre := raise v.anchor v.newest v.lowestAboveAnchor
  let a := pre.or v.anchor
  let base := a.getD 0
  let ids := v.items.map (·.id)
  let fresh := v.items.filter fun i => !i.stored
  let pf := pageProvenFrom ids v.closed ((listMax ids).getD 0)
  let newestAfter := optMax v.newest (listMax (fresh.map (·.id)))
  let rows := fresh.map fun i => Prim.noteStored i.id
  let others := (fresh.filter fun i => base + 1 < i.id).flatMap fun i =>
    (((⟨0, 0, 0⟩ : Space) :: i.otherSpaces).filter (· != v.space)).map fun sp =>
      Prim.add sp (base + 1) (if v.space = ⟨0, 0, 0⟩ then v.closed.1 - 1 else i.id - 1)
  if v.space = ⟨0, 0, 0⟩ then
    let f := max base (v.newest.getD 0)
    let lowest := if f + 1 ≤ pf - 1 then some ((v.lowestAboveAnchor.map (min (f + 1))).getD (f + 1))
      else v.lowestAboveAnchor
    pre.toList.map Prim.setAnchor ++ rows ++ [Prim.add ⟨0, 0, 0⟩ (f + 1) (pf - 1)] ++ others ++
      (raise a newestAfter lowest).toList.map Prim.setAnchor
  else
    let floor := max (max base (v.spaceNewest.getD 0)) v.mark
    let post := if fresh.any (fun i => base + 1 < i.id) then none else raise a newestAfter v.lowestAboveAnchor
    pre.toList.map Prim.setAnchor ++ rows ++ others ++ [Prim.addIn v.space (floor + 1) (pf - 1)] ++
      post.toList.map Prim.setAnchor

end SyncCore.Index
