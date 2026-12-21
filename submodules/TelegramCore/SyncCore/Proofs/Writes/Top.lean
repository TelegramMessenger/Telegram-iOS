import Model.WriteModel
import Proofs.Index.Upper
import Proofs.Index.Holes
import Proofs.Index.Anchor
import Proofs.Index.Fill
import Proofs.Index.Random

/-!
A dialog's top as a linked write, proved (phase C4b.1, Task 5). `L1Call.prims_refines`: each index move a write asks for
is, as C4a's decision applied to the store its view was read off, the model write `L1Call.apply` names, so the
refinements below compose with C4a's (Postbox's tables are written by C4a's decisions alone). `writeDialogTop_refines`:
the moves of `writeDialogTop`, read off a store whose derived anchor is raised (Postbox raises it at every write), applied
in order, are the model's dialog top (`HStore.dialogTopAll`, the history world's `dialogTop` move) and the raise every
write ends with. Through `HStore.Same` it carries to Postbox's store as C4a's do (`hInv_store_same`).
-/

namespace Model

open SyncCore.History (listMin listMax topId)
open SyncCore.Writes

/-! ### Each move is C4a's decision -/

/-- The primitives C4a's decision for an index move writes, read off the store `s` it is applied to (`e` the messages'
spaces). -/
def _root_.SyncCore.Writes.L1Call.prims (e : Nat → MsgSpaces) (s : HStore) : L1Call → List SyncCore.Index.Prim
  | .storeUpper ids => SyncCore.Index.decideUpper (s.storeView e ids)
  | .addHole sp lo hi => SyncCore.Index.decideAddHole sp lo hi
  | .addHoleEverywhere lo hi => SyncCore.Index.decideAddHoleEverywhere s.threadMarks lo hi
  | .setAnchor a => SyncCore.Index.decideAnchor (s.anchorView a) a
  | .storeFill sp page closed => SyncCore.Index.decideFill (s.fillView e sp page closed)
  | .deleteIds ids => ids.map SyncCore.Index.Prim.noteDeleted
  | .markUnverified _ => []
  | .closeRange sp lo hi => SyncCore.Index.decideCloseRange sp lo hi ++
    (if sp = ⟨0, 0, 0⟩ then SyncCore.Index.decideRaise (s.closeRangeWrite sp lo hi).raiseView else [])
  | .raiseMark th closed top => SyncCore.Index.decideMark (s.markView th closed) th top
  | .storeRandom ids => SyncCore.Index.decideRandom (s.storeView e ids)
  | .deleteAsReceived ids => ids.map SyncCore.Index.Prim.noteDeleted
  | .dropAnchor => []
  | .markUnverifiedAll => []

theorem foldl_noteDeleted : ∀ (ids : List Nat) (s : HStore),
    (ids.map SyncCore.Index.Prim.noteDeleted).foldl Prim.apply s =
      { s with stored := s.stored.filter fun i => !ids.contains i,
               unverified := s.unverified.filter fun i => !ids.contains i }
  | [], s => by
    simp only [List.map_nil, List.foldl_nil, List.contains_nil, Bool.not_false]
    rw [List.filter_eq_self.2 (by simp), List.filter_eq_self.2 (by simp)]
  | id :: ids, s => by
    simp only [List.map_cons, List.foldl_cons, Prim.apply, HStore.deleteId]
    rw [foldl_noteDeleted ids]
    simp only [List.filter_filter, List.contains_cons]
    congr 2 <;> (funext x; by_cases h : x = id <;> simp [h, Bool.and_comm, bne])

/-- Each index move, as C4a's decision writes it, is its model write (a fill's page of a space below the custom tags'
pseudo-threads; `markUnverified` is no index move). -/
theorem _root_.SyncCore.Writes.L1Call.prims_refines (e : Nat → MsgSpaces) (he : NoThreadZero e)
    (hb : ThreadsBelowBase e) (s : HStore) (hw : ThreadsNonZero s) (c : L1Call)
    (hsp : ∀ sp page closed, c = .storeFill sp page closed → sp.thread < customBase)
    (hu : ∀ ids, c ≠ .markUnverified ids) (hd : c ≠ .dropAnchor) (hm : c ≠ .markUnverifiedAll) :
    (c.prims e s).foldl Prim.apply s = c.apply (fun i => (e i).spaces) s := by
  cases c with
  | storeUpper ids => exact decideUpper_refines s e he ids
  | addHole sp lo hi => exact decideAddHole_refines s sp lo hi
  | addHoleEverywhere lo hi => exact decideAddHoleEverywhere_refines s hw lo hi
  | setAnchor a => exact decideAnchor_refines s a
  | storeFill sp page closed => exact decideFill_refines s e he hb sp (hsp sp page closed rfl) page closed
  | deleteIds ids => exact foldl_noteDeleted ids s
  | markUnverified ids => exact absurd rfl (hu ids)
  | closeRange sp lo hi =>
    simp only [L1Call.prims, L1Call.apply, List.foldl_append, decideCloseRange_refines]
    split
    · exact decideRaise_refines _
    · rfl
  | raiseMark th closed top => exact decideMark_refines s th top closed
  | storeRandom ids => exact decideRandom_refines s e he ids
  | deleteAsReceived ids => exact foldl_noteDeleted ids s
  | dropAnchor => exact absurd rfl hd
  | markUnverifiedAll => exact absurd rfl hm

/-! ### Writes beside the anchor -/

/-- A write that reads and writes nothing of the anchor: it commutes with setting it. -/
def SyncOp (f : HStore → HStore) : Prop := ∀ (t : HStore) (y : Option Nat), f { t with synced := y } = { f t with synced := y }

theorem syncOp_addIn (sp : Space) (lo hi : Nat) : SyncOp (·.addIn sp lo hi) := by
  intro t y
  by_cases h : sp = Space.main <;> simp [HStore.addIn, HStore.withHolesIn, HStore.holesIn, h]

theorem syncOp_foldl {α : Type} (f : HStore → α → HStore) (hf : ∀ x, SyncOp (f · x)) :
    ∀ l : List α, SyncOp (fun t => l.foldl f t)
  | [] => fun _ _ => rfl
  | x :: l => fun t y => by
    simp only [List.foldl_cons]
    rw [show f { t with synced := y } x = { f t x with synced := y } from hf x t y]
    exact syncOp_foldl f hf l _ y

theorem syncOp_addAllIn (sps : List Space) (lo hi : Nat) : SyncOp (·.addAllIn sps lo hi) :=
  syncOp_foldl _ (fun sp => syncOp_addIn sp lo hi) sps

theorem syncOp_addFanIn (sp : Space) (lo hi : Nat) : SyncOp (·.addFanIn sp lo hi) := by
  intro t y
  dsimp only
  unfold HStore.addFanIn
  have hr : ({ t with synced := y } : HStore).reaches sp = t.reaches sp := rfl
  rw [hr]
  split
  · exact syncOp_addIn sp lo hi t y
  · rfl

theorem syncOp_addFanAllIn (sps : List Space) (lo hi : Nat) : SyncOp (·.addFanAllIn sps lo hi) :=
  syncOp_foldl _ (fun sp => syncOp_addFanIn sp lo hi) sps

theorem syncOp_addOthersEvery (lo hi : Nat) : SyncOp (·.addOthersEvery lo hi) := by
  intro t y
  dsimp only
  unfold HStore.addOthersEvery
  have hw : ({ t with synced := y } : HStore).writtenThreads = t.writtenThreads := rfl
  rw [hw, show ({ t with synced := y } : HStore).addAllIn tagSpaces lo hi = { t.addAllIn tagSpaces lo hi with synced := y }
    from syncOp_addAllIn tagSpaces lo hi t y]
  refine syncOp_foldl (fun u th => (u.addIn ((some th, 0) : Space) (max lo (u.markOf th + 1)) hi).addFanAllIn
    (HStore.threadTagSpaces th) lo hi) (fun th u z => ?_) _ _ y
  show (({ u with synced := z } : HStore).addIn ((some th, 0) : Space)
      (max lo (({ u with synced := z } : HStore).markOf th + 1)) hi).addFanAllIn (HStore.threadTagSpaces th) lo hi = _
  rw [show ({ u with synced := z } : HStore).markOf th = u.markOf th from rfl,
    show ({ u with synced := z } : HStore).addIn ((some th, 0) : Space) (max lo (u.markOf th + 1)) hi =
      { u.addIn ((some th, 0) : Space) (max lo (u.markOf th + 1)) hi with synced := z } from syncOp_addIn _ _ _ u z]
  exact syncOp_addFanAllIn _ _ _ _ z

theorem syncOp_holeEvery (lo hi : Nat) : SyncOp (·.holeEvery lo hi) := by
  intro t y
  dsimp only
  unfold HStore.holeEvery
  rw [show ({ t with synced := y } : HStore).addIn Space.main lo hi = { t.addIn Space.main lo hi with synced := y }
    from syncOp_addIn _ _ _ t y]
  exact syncOp_addOthersEvery lo hi _ y

theorem syncOp_addHoleWrite (sp : SyncCore.Index.Space) (lo hi : Nat) : SyncOp (·.addHoleWrite sp lo hi) := by
  intro t y
  dsimp only
  unfold HStore.addHoleWrite
  split
  · rfl
  · split
    · exact syncOp_addAllIn _ _ _ t y
    · split
      · exact syncOp_addFanAllIn _ _ _ t y
      · exact syncOp_addIn _ _ _ t y

theorem holeEvery_synced (t : HStore) (y : Option Nat) (lo hi : Nat) :
    ({ t with synced := y } : HStore).holeEvery lo hi = { t.holeEvery lo hi with synced := y } :=
  syncOp_holeEvery lo hi t y

theorem addHoleWrite_synced (t : HStore) (y : Option Nat) (sp : SyncCore.Index.Space) (lo hi : Nat) :
    ({ t with synced := y } : HStore).addHoleWrite sp lo hi = { t.addHoleWrite sp lo hi with synced := y } :=
  syncOp_addHoleWrite sp lo hi t y

/-- A store whose raise leaves its anchor keeps it with holes added and its newest stored id kept
(`raised_synced_of_wider`, for stores that differ below the newest). -/
theorem raised_synced_of_wider_max {s t : HStore} (hfix : s.raised.synced = s.synced)
    (hst : listMax t.stored = listMax s.stored) (hsy : t.synced = s.synced) (hh : ∀ i, s.hole i → t.hole i) :
    t.raised.synced = t.synced := by
  cases ha : s.synced with
  | none => exact raised_synced_of_none t (Or.inl (hsy.trans ha))
  | some a =>
    cases hn : listMax s.stored with
    | none => exact raised_synced_of_none t (Or.inr (by rw [hst]; exact hn))
    | some n =>
      rw [raised_synced_of s ha hn, ha] at hfix
      have hT : raiseTarget t.holes a n ≤ raiseTarget s.holes a n := raiseTarget_mono (fun i h => hh i h)
      have hs : raiseTarget s.holes a n ≤ a := by simp at hfix; omega
      rw [raised_synced_of t (hsy.trans ha) (by rw [hst]; exact hn), hsy, ha]
      congr 1; omega

/-- A store whose raise leaves its anchor is raised. -/
theorem raised_of_synced {t : HStore} (h : t.raised.synced = t.synced) : t.raised = t := by
  obtain ⟨y, hy⟩ := raised_eq t
  rw [hy] at h ⊢
  simp only at h
  rw [h]

/-! ### The dialog's top -/

theorem listMin_filter_isNone (l : List Nat) (p : Nat → Bool) : (listMin (l.filter p)).isNone = !l.any p := by
  cases h : listMin (l.filter p) with
  | none =>
    have hf : l.filter p = [] := by
      cases hc : l.filter p with
      | nil => rfl
      | cons x r => rw [hc] at h; simp [listMin] at h
    have ha : l.any p = false := by
      rw [Bool.eq_false_iff]
      intro ha
      obtain ⟨x, hx, hp⟩ := List.any_eq_true.mp ha
      have hm : x ∈ l.filter p := List.mem_filter.mpr ⟨hx, hp⟩
      rw [hf] at hm
      cases hm
    simp [ha]
  | some lo =>
    have hm := List.mem_filter.mp (listMin_mem h)
    have ha : l.any p = true := List.any_eq_true.mpr ⟨lo, hm.1, hm.2⟩
    simp [ha]

/-- The model's main hole over a confirming chat's ids above the top is Postbox's `addHole` in the main history. -/
theorem addHoleWrite_main (t : HStore) {lo : Nat} (hlo : lo ≤ topId) :
    t.addHoleWrite ⟨0, 0, 0⟩ lo topId =
      ({ t with holes := t.holes ++ uncovered t.holes lo topId } : HStore).addAllIn tagSpaces lo topId := by
  unfold HStore.addHoleWrite
  rw [if_neg (by omega), if_pos rfl]
  simp only [HStore.addAllIn, List.foldl_cons]
  rfl

/-- `[lo, hi]` in every space, the model's dialog top's form. -/
theorem holeEvery_eq (t : HStore) (lo hi : Nat) :
    t.holeEvery lo hi = ({ t with holes := t.holes ++ uncovered t.holes lo hi } : HStore).addOthersEvery lo hi := rfl

/-- The dialog's top's moves, read off a raised store whose stored ids are ids (at most `topId`), applied in order, are
the model's dialog top and the raise. -/
theorem writeDialogTop_refines (s : HStore) (m : Nat → List Space) (a : TopArgs) (hs : s.raised = s)
    (hb : ∀ i ∈ s.stored, i ≤ topId) :
    L1Call.applyAll m s (writeDialogTop (s.topView a.top) a) = (s.dialogTopAll m a.confirms a.newState a.top).raised := by
  obtain ⟨T, cf, ns⟩ := a
  -- The top's store, raised before and after (Postbox's `.UpperHistoryBlock`).
  have hup : s.storeUpper m [T] = (((if s.stored.contains T then s else s.storeOutAllFresh m T).clearAboveIf
      (s.clearsAbove T) T).clearTagsAboveIf (s.clearsAbove T) T).raised := by
    simp only [HStore.storeUpper, listMax, Option.elim, hs, List.foldl_cons, List.foldl_nil, HStore.storeOutAll]
  generalize hX : ((if s.stored.contains T then s else s.storeOutAllFresh m T).clearAboveIf
      (s.clearsAbove T) T).clearTagsAboveIf (s.clearsAbove T) T = X at hup
  -- What the top's store keeps of the main history.
  generalize hB1 : (if s.stored.contains T then s else s.storeOutFresh T) = B1
  have hXm : MainEq X (B1.clearAboveIf (s.clearsAbove T) T) := by
    rw [← hX, ← hB1]
    refine (clearTagsAboveIf_mainEq _ _ _).trans (MainEq.clearAboveIf ?_ _ T)
    split
    · exact MainEq.refl _
    · exact storeOutAllFresh_mainEq _ _ _
  have hB1sy : B1.synced = s.synced := by rw [← hB1]; split <;> rfl
  have hB1st : B1.stored = s.stored ∨ B1.stored = s.stored ++ [T] := by
    rw [← hB1]; split
    · exact Or.inl rfl
    · exact Or.inr rfl
  have hXsy : X.synced = s.synced := by rw [hXm.synced, clearAboveIf_synced, hB1sy]
  have hXst : X.stored = B1.stored := by rw [hXm.stored, clearAboveIf_stored]
  have hfilter : X.stored.filter (T < ·) = s.stored.filter (T < ·) := by
    rw [hXst]
    rcases hB1st with h | h
    · rw [h]
    · rw [h, List.filter_append]; simp
  have htk : X.topTakesAnchor cf ns T = takesAnchor (s.topView T) ⟨T, cf, ns⟩ := by
    unfold HStore.topTakesAnchor takesAnchor HStore.topView
    rw [hXsy]
    cases s.synced with
    | some x => rfl
    | none =>
      dsimp only
      rw [listMin_filter_isNone, ← listMin_filter_isNone X.stored, hfilter, listMin_filter_isNone]
  -- The anchor the model's holes start from.
  have hXan : X.anchor = (s.topView T).anchor.getD 0 := by
    simp only [HStore.anchor, HStore.topView, hXsy]
  -- The raise after the top's store changes only the anchor.
  obtain ⟨y, hy⟩ := raised_eq X
  unfold L1Call.applyAll writeDialogTop HStore.dialogTopAll
  dsimp only
  rw [hX, hfilter, htk]
  simp only [List.foldl_append, List.foldl_cons, List.foldl_nil, L1Call.apply, hup]
  -- A confirming chat's ids stored above the top.
  have hTV : (s.topView T).lowestAbove = listMin (s.stored.filter (T < ·)) := rfl
  rw [hTV]
  cases hL : listMin (s.stored.filter (T < ·)) with
  | none =>
    simp only [Option.map, Option.toList, Bool.false_eq_true, ↓reduceIte, List.foldl_nil, List.nil_append,
      ite_self]
    by_cases hc : takesAnchor (s.topView T) ⟨T, cf, ns⟩ = true
    · simp only [hc, ↓reduceIte, List.foldl_cons, List.foldl_nil, L1Call.apply, HStore.writeAnchor]
      rw [hy, holeEvery_synced, hXan, holeEvery_eq]
    · simp only [hc, Bool.false_eq_true, ↓reduceIte, List.foldl_nil]
  | some lo =>
    have hlo := List.mem_filter.mp (listMin_mem hL)
    have hloT : T < lo := by simpa using hlo.2
    cases cf
    · simp only [Option.map, Option.toList, Bool.false_eq_true, ↓reduceIte, List.foldl_nil, List.nil_append]
      by_cases hc : takesAnchor (s.topView T) ⟨T, false, ns⟩ = true
      · simp only [hc, ↓reduceIte, List.foldl_cons, List.foldl_nil, L1Call.apply, HStore.writeAnchor]
        rw [hy, holeEvery_synced, hXan, holeEvery_eq]
      · simp only [hc, Bool.false_eq_true, ↓reduceIte, List.foldl_nil]
    · -- A confirming chat keeping ids above its top takes no anchor from it.
      have hc : takesAnchor (s.topView T) ⟨T, true, ns⟩ = false := by
        unfold takesAnchor
        cases (s.topView T).anchor <;> simp [hTV, hL]
      have hlotop : lo ≤ topId := hb lo hlo.1
      have hloB : lo ∈ B1.stored := by rcases hB1st with h | h <;> rw [h] <;> simp [hlo.1]
      have hcl : B1.clearAboveIf (s.clearsAbove T) T = B1 := by
        unfold HStore.clearAboveIf HStore.clearAbove
        split
        · rw [if_neg]
          intro hall
          have := List.all_eq_true.mp hall lo hloB
          simp at this
          omega
        · rfl
      have hholes : ∀ i, s.hole i → X.hole i := by
        intro i hi
        rw [hXm.hole i, hcl, ← hB1]
        split
        · exact hi
        · obtain ⟨h, hm, h1, h2⟩ := hi
          exact ⟨h, by simp [HStore.storeOutFresh, hm], h1, h2⟩
      have hn : listMax X.stored = listMax s.stored := by
        rw [hXst]
        rcases hB1st with h | h
        · rw [h]
        · rw [h, listMax_append]
          cases hm : listMax s.stored with
          | none => rw [listMax_none hm] at hlo; cases hlo.1
          | some n =>
            have : lo ≤ n := listMax_ge hm lo hlo.1
            simp only [listMax, Option.elim, SyncCore.Index.optMax]
            congr 1
            omega
      have hXr : X.raised = X :=
        raised_of_synced (raised_synced_of_wider_max (by rw [hs]) hn hXsy hholes)
      simp only [hc, Option.map, Option.toList, Bool.false_eq_true, ↓reduceIte, List.foldl_cons, List.foldl_nil,
        List.append_nil, L1Call.apply]
      rw [hXr, addHoleWrite_main X hlotop]
      -- The hole over them keeps the anchor raised.
      generalize hC : ({ X with holes := X.holes ++ uncovered X.holes lo topId } : HStore).addAllIn tagSpaces lo topId = C
      have hCm : MainEq C { X with holes := X.holes ++ uncovered X.holes lo topId } := by
        rw [← hC]; exact addAllIn_mainEq _ tagSpaces_ne _ _
      refine (raised_of_synced (raised_synced_of_wider_max (s := X) (by rw [hXr]) ?_ ?_ ?_)).symm
      · rw [hCm.stored]
      · rw [hCm.synced]
      · intro i hi
        rw [hCm.hole i]
        obtain ⟨h, hm, h1, h2⟩ := hi
        exact ⟨h, List.mem_append_left _ hm, h1, h2⟩

/-- The history world's dialog top (`HistoryWorld.next`'s `.dialogTop`) is the write's moves applied to the chat's store,
on a raised store (Postbox raises at every write) of ids. -/
theorem writeDialogTop_world (w : HistoryWorld) (peer : Nat) (ns : Bool) {c : HChat} (hc : w.chat? peer = some c)
    {top : Nat} (ht : listMax c.server = some top) (hs : (w.store peer).raised = w.store peer)
    (hb : ∀ i ∈ (w.store peer).stored, i ≤ topId) :
    w.next (.dialogTop peer ns) = some (w.setStore peer (L1Call.applyAll w.spacesOf (w.store peer)
      (writeDialogTop ((w.store peer).topView top) ⟨top, c.reconciles, ns⟩))) := by
  have h := writeDialogTop_refines (w.store peer) w.spacesOf ⟨top, c.reconciles, ns⟩ hs hb
  dsimp only at h
  rw [h]
  simp [HistoryWorld.next, hc, ht, HistoryWorld.writeStore]

end Model
