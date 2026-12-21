import Proofs.Index.Random
import SyncCore.Index.Anchor

/-!
The anchor's writes proved against the model (phase C4a.2, Task 10): the raise on its own is `HStore.raised`
(`decideRaise_refines`), the anchor's write is `HStore.writeAnchor`, the write then the raise (`decideAnchor_refines`),
and a thread's fill mark is `HStore.raiseMark` (`decideMark_refines`), each applied to the store its view was read off.
-/

namespace Model

open SyncCore.Index
open SyncCore.History (listMax)

theorem notCovered_uncovered (parts : List (Nat × Nat)) (lo hi : Nat) :
    notCovered parts lo hi = uncovered parts lo hi := rfl

/-- The raise on its own, read off a store, is the store's derived anchor's raise. -/
theorem decideRaise_refines (s : HStore) : (decideRaise s.raiseView).foldl Prim.apply s = s.raised :=
  (raise_view s).symm

/-- The anchor's write, read off a store with the lowest hole above the written anchor, is the write then the raise. -/
theorem decideAnchor_refines (s : HStore) (a : Nat) :
    (decideAnchor (s.anchorView a) a).foldl Prim.apply s = s.writeAnchor a := by
  have h := raise_view ({ s with synced := some a } : HStore)
  simp only [Option.bind_some] at h
  simp only [decideAnchor, HStore.anchorView, HStore.writeAnchor, List.foldl_cons, h]
  rfl

/-- One primitive asked when `c` holds, nothing otherwise. -/
theorem foldl_ite_one (s : HStore) (c : Bool) (p : Prim) (t : HStore) (h : Prim.apply s p = t) :
    (if c = true then [p] else []).foldl Prim.apply s = if c = true then t else s := by
  cases c <;> simp [h]

/-- A thread's fill mark, read off a store, is the model's raise of it. -/
theorem decideMark_refines (s : HStore) (th top : Nat) (closed : List (Nat × Nat)) :
    (decideMark (s.markView th closed) th top).foldl Prim.apply s = s.raiseMark th closed top := by
  simp only [decideMark, HStore.markView, HStore.raiseMark, HStore.anchor, notCovered_uncovered]
  exact foldl_ite_one s _ _ _ rfl

end Model
