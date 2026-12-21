import Model.WriteModel
import Proofs.Writes.Top
import Proofs.Writes.Expand
import Proofs.Writes.Runs

/-!
The account reset's write of one chat, proved (phase C4b.2a, Task 4). `writeResetChat_refines`: the moves of
`writeResetChat`, read off a raised store (`HStore.resetView`) and applied in order, are the model's account reset of the
chat (`HStore.resetChat`: `accountResetStoreAll` and its kin, `channelResetStoreAll`) and the raise every write ends with,
but for the model's ghost of what the chat is owed (`behind`), which no index move writes: the reset drops it where the
pts jumps, and the moves leave it as it was.
-/

namespace Model

open SyncCore.History (listMin listMax topId)
open SyncCore.Writes

/-! ### Writes beside the ghost of what is owed -/

/-- A write that reads and writes nothing of what is owed: it commutes with setting it. -/
def BehindOp (f : HStore → HStore) : Prop :=
  ∀ (t : HStore) (b : List Nat), f { t with behind := b } = { f t with behind := b }

theorem behindOp_addIn (sp : Space) (lo hi : Nat) : BehindOp (·.addIn sp lo hi) := by
  intro t b
  by_cases h : sp = Space.main <;> simp [HStore.addIn, HStore.withHolesIn, HStore.holesIn, h]

theorem behindOp_removeIn (sp : Space) (lo hi : Nat) : BehindOp (·.removeIn sp lo hi) := by
  intro t b
  by_cases h : sp = Space.main <;> simp [HStore.removeIn, HStore.withHolesIn, HStore.holesIn, h]

theorem behindOp_foldl {α : Type} (f : HStore → α → HStore) (hf : ∀ x, BehindOp (f · x)) :
    ∀ l : List α, BehindOp (fun t => l.foldl f t)
  | [] => fun _ _ => rfl
  | x :: l => fun t b => by
    simp only [List.foldl_cons]
    rw [show f { t with behind := b } x = { f t x with behind := b } from hf x t b]
    exact behindOp_foldl f hf l _ b

theorem behindOp_addAllIn (sps : List Space) (lo hi : Nat) : BehindOp (·.addAllIn sps lo hi) :=
  behindOp_foldl _ (fun sp => behindOp_addIn sp lo hi) sps

theorem behindOp_addFanIn (sp : Space) (lo hi : Nat) : BehindOp (·.addFanIn sp lo hi) := by
  intro t b
  dsimp only
  unfold HStore.addFanIn
  have hr : ({ t with behind := b } : HStore).reaches sp = t.reaches sp := rfl
  rw [hr]
  split
  · exact behindOp_addIn sp lo hi t b
  · rfl

theorem behindOp_addFanAllIn (sps : List Space) (lo hi : Nat) : BehindOp (·.addFanAllIn sps lo hi) :=
  behindOp_foldl _ (fun sp => behindOp_addFanIn sp lo hi) sps

theorem behindOp_addOthersEvery (lo hi : Nat) : BehindOp (·.addOthersEvery lo hi) := by
  intro t b
  dsimp only
  unfold HStore.addOthersEvery
  have hw : ({ t with behind := b } : HStore).writtenThreads = t.writtenThreads := rfl
  rw [hw, show ({ t with behind := b } : HStore).addAllIn tagSpaces lo hi = { t.addAllIn tagSpaces lo hi with behind := b }
    from behindOp_addAllIn tagSpaces lo hi t b]
  refine behindOp_foldl (fun u th => (u.addIn ((some th, 0) : Space) (max lo (u.markOf th + 1)) hi).addFanAllIn
    (HStore.threadTagSpaces th) lo hi) (fun th u z => ?_) _ _ b
  show (({ u with behind := z } : HStore).addIn ((some th, 0) : Space)
      (max lo (({ u with behind := z } : HStore).markOf th + 1)) hi).addFanAllIn (HStore.threadTagSpaces th) lo hi = _
  rw [show ({ u with behind := z } : HStore).markOf th = u.markOf th from rfl,
    show ({ u with behind := z } : HStore).addIn ((some th, 0) : Space) (max lo (u.markOf th + 1)) hi =
      { u.addIn ((some th, 0) : Space) (max lo (u.markOf th + 1)) hi with behind := z } from behindOp_addIn _ _ _ u z]
  exact behindOp_addFanAllIn _ _ _ _ z

theorem behindOp_removeTags (lo hi : Nat) : BehindOp (·.removeTags lo hi) :=
  behindOp_foldl _ (fun sp => behindOp_removeIn sp lo hi) tagSpaces

theorem behindOp_storeOutAllFresh (m : Nat → List Space) (id : Nat) : BehindOp (·.storeOutAllFresh m id) := by
  intro t b
  dsimp only
  unfold HStore.storeOutAllFresh
  rw [show ({ t with behind := b } : HStore).storeOutFresh id = { t.storeOutFresh id with behind := b } from rfl,
    show ({ t with behind := b } : HStore).anchor = t.anchor from rfl]
  exact behindOp_addFanAllIn _ _ _ _ b

theorem behindOp_raised : BehindOp HStore.raised := by
  intro t b
  obtain ⟨y, hy⟩ := raised_eq t
  have hb : ({ t with behind := b } : HStore).raised.synced = t.raised.synced := by
    simp only [HStore.raised]
    split <;> (try split) <;> rfl
  obtain ⟨y', hy'⟩ := raised_eq ({ t with behind := b } : HStore)
  rw [hy', hy]
  rw [hy', hy] at hb
  simp only at hb
  rw [hb]

theorem behindOp_clearAbove (x : Nat) : BehindOp (·.clearAbove x) := by
  intro t b
  dsimp only
  unfold HStore.clearAbove
  split <;> rfl

theorem behindOp_clearTagsAbove (x : Nat) : BehindOp (·.clearTagsAbove x) := by
  intro t b
  dsimp only
  unfold HStore.clearTagsAbove
  have hs : ({ t with behind := b } : HStore).stored = t.stored := rfl
  rw [hs]
  split
  · exact behindOp_removeTags x topId t b
  · rfl

theorem behindOp_clearAboveIf (c : Bool) (x : Nat) : BehindOp (·.clearAboveIf c x) := by
  intro t b
  cases c
  · rfl
  · exact behindOp_clearAbove x t b

theorem behindOp_clearTagsAboveIf (c : Bool) (x : Nat) : BehindOp (·.clearTagsAboveIf c x) := by
  intro t b
  cases c
  · rfl
  · exact behindOp_clearTagsAbove x t b

/-! ### The view and the model's write -/

/-- What the reset reads of a chat whose dialog's top is `top` (0 for none, or a chat the answer does not list). -/
def HStore.resetView (s : HStore) (top : Nat) : ResetView :=
  { anchor := s.synced, newest := listMax s.stored, above := s.stored.filter (top < ·) }

/-- The dialog's top a reset's case names (0 for none). -/
def _root_.SyncCore.Writes.ResetArgs.top : ResetArgs → Nat
  | .unlisted _ | .channelNoTop => 0
  | .chat top _ _ | .channelPast top _ | .channelAt top _ | .channelMoved top _ _ _ => top

/-- The model's account reset of one chat, the case `a` (`HoleStoreRun`'s `hostReset` and `hostChannelReset`; a forum's
topics are the reset's other calls). -/
def HStore.resetChat (m : Nat → List Space) (s : HStore) : ResetArgs → HStore
  | .unlisted true => accountResetStoreAll m s []
  | .unlisted false => channelResetStoreAll m s .unlisted
  | .chat top tops past =>
    if past then
      (if top == 0 then accountResetPastNoTopAll s
       else if tops.isEmpty then accountResetPastGhostAll s top else accountResetPastStoreAll m s top)
    else if top == 0 then accountResetNoTopAll m s
    else if tops.isEmpty then accountResetGhostAll m s top else accountResetStoreAll m s [top]
  | .channelPast top tops =>
    if tops.isEmpty then channelResetGhostAll m s (.past top) else channelResetStoreAll m s (.past top)
  | .channelAt top tops =>
    if tops.isEmpty then channelResetGhostAll m s (.atAnswer top) else channelResetStoreAll m s (.atAnswer top)
  | .channelMoved top tops fresh _ =>
    if tops.isEmpty then channelResetGhostAll m s (if fresh then .fresh top else .ahead top)
    else channelResetStoreAll m s (if fresh then .fresh top else .ahead top)
  | .channelNoTop => channelResetStoreAll m s .dropAnchor

/-- The cases the model draws: a dialog's top, when there is one, an id and the one top the reset stores, or none when
it is a ghost (deleted while the answer was in flight, C4b.2b); a fresh channel's `storedAny` what the store holds. -/
def _root_.SyncCore.Writes.ResetArgs.Modeled (s : HStore) : ResetArgs → Prop
  | .unlisted _ | .channelNoTop => True
  | .chat top tops _ => (tops = (if top = 0 then [] else [top]) ∨ tops = []) ∧ top ≤ topId
  | .channelPast top tops | .channelAt top tops => (tops = [top] ∨ tops = []) ∧ 1 ≤ top ∧ top ≤ topId
  | .channelMoved top tops fresh storedAny =>
    (tops = [top] ∨ tops = []) ∧ 1 ≤ top ∧ top ≤ topId ∧ (fresh → storedAny = !s.stored.isEmpty)

/-! ### The reset's hole -/

/-- The reset's hole in every space from 1 is the model's. -/
theorem resetHoles_eq (t : HStore) :
    t.holeEvery 1 topId = ({ t with holes := t.holes ++ uncovered t.holes 1 topId } : HStore).addOthersEvery 1 topId :=
  holeEvery_eq t 1 topId

/-- A confirming chat's first step in the model (every space holed from 1, the anchor dropped, nothing owed) is the
reset's hole with the anchor and what is owed set. -/
theorem acct_s0 (s : HStore) :
    (({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } : HStore).addOthersEvery
      1 topId) = { s.holeEvery 1 topId with synced := none, behind := [] } := by
  rw [resetHoles_eq]
  have h1 := syncOp_addOthersEvery 1 topId
    ({ s with holes := s.holes ++ uncovered s.holes 1 topId, behind := [] } : HStore) none
  have h2 := behindOp_addOthersEvery 1 topId ({ s with holes := s.holes ++ uncovered s.holes 1 topId } : HStore) []
  exact h1.trans (congrArg (fun t : HStore => ({ t with synced := none } : HStore)) h2)

/-- The same step of a channel (the anchor kept). -/
theorem chan_s0 (s : HStore) : channelResetHoles s = s.holeEvery 1 topId := (resetHoles_eq s).symm

/-- A store with no anchor is raised. -/
theorem raised_of_none {t : HStore} (h : t.synced = none) : t.raised = t :=
  raised_of_synced (raised_synced_of_none t (Or.inl h))

/-! ### A confirming chat the answer does not list -/

theorem reset_unlisted_confirming (m : Nat → List Space) (s : HStore) :
    L1Call.applyAll m s (writeResetChat (s.resetView 0) (.unlisted true)).all =
      { (s.resetChat m (.unlisted true)).raised with behind := s.behind } := by
  show ({ s.holeEvery 1 topId with synced := none } : HStore) =
    { (accountResetStoreAll m s []).raised with behind := s.behind }
  have hm : accountResetStoreAll m s [] = { s.holeEvery 1 topId with synced := none, behind := [] } := acct_s0 s
  rw [hm, raised_of_none rfl]
  have hb : (s.holeEvery 1 topId).behind = s.behind := (shell_holeEvery s 1 topId).behind
  rw [← hb]

/-! ### Common steps -/

theorem BehindOp.behind_eq {f : HStore → HStore} (hf : BehindOp f) (t : HStore) : (f t).behind = t.behind := by
  have h := congrArg HStore.behind (hf t t.behind)
  have e : (⟨t.stored, t.holes, t.unverified, t.synced, t.behind, t.spaceHoles, t.marks⟩ : HStore) = t := rfl
  rw [e] at h
  exact h

theorem with_behind_of {t : HStore} {b : List Nat} (h : t.behind = b) : ({ t with behind := b } : HStore) = t := by
  subst h; rfl

/-- The reset's hole keeps a raised store raised. -/
theorem holeEvery_raised {s : HStore} (hs : s.raised = s) : (s.holeEvery 1 topId).raised = s.holeEvery 1 topId := by
  have hS := shell_holeEvery s 1 topId
  refine raised_of_synced (raised_synced_of_wider (s := s) (by rw [hs]) hS.stored hS.synced (fun i hi => ?_))
  rw [hole_iff_holeIn_main] at hi ⊢
  exact (holeIn_holeEvery_iff s 1 topId Space.main i).mpr (Or.inl hi)

/-- A dialog's top stored onto a raised store. -/
theorem storeUpper_one (m : Nat → List Space) {t : HStore} (ht : t.raised = t) (T : Nat) :
    t.storeUpper m [T] =
      (((t.storeOutAll m T).clearAboveIf (t.clearsAbove T) T).clearTagsAboveIf (t.clearsAbove T) T).raised := by
  simp only [HStore.storeUpper, listMax, Option.elim, ht, List.foldl_cons, List.foldl_nil]

/-- A top stored `.Random` onto a raised store. -/
theorem storeRandom_one (m : Nat → List Space) {t : HStore} (ht : t.raised = t) (T : Nat) :
    t.storeRandom m [T] = (t.storeOutAll m T).raised := by
  simp only [HStore.storeRandom, ht, List.foldl_cons, List.foldl_nil]

/-! ### A channel the answer does not list, or lists with no top -/

theorem reset_unlisted_channel (m : Nat → List Space) (s : HStore) (hs : s.raised = s) :
    L1Call.applyAll m s (writeResetChat (s.resetView 0) (.unlisted false)).all =
      { (s.resetChat m (.unlisted false)).raised with behind := s.behind } := by
  show s.holeEvery 1 topId = { (channelResetHoles s).raised with behind := s.behind }
  rw [chan_s0, holeEvery_raised hs, with_behind_of (shell_holeEvery s 1 topId).behind]

/-- The store with its anchor set. -/
def HStore.withSynced (t : HStore) (y : Option Nat) : HStore := { t with synced := y }

/-- The store with everything it stores unverified. -/
def HStore.unverifyAll (t : HStore) : HStore := { t with unverified := t.unverified ++ t.stored }

theorem reset_channelNoTop (m : Nat → List Space) (s : HStore) :
    L1Call.applyAll m s (writeResetChat (s.resetView 0) .channelNoTop).all =
      { (s.resetChat m .channelNoTop).raised with behind := s.behind } := by
  have hl : L1Call.applyAll m s (writeResetChat (s.resetView 0) .channelNoTop).all =
      ((s.holeEvery 1 topId).withSynced none).unverifyAll := rfl
  have hm : s.resetChat m .channelNoTop = ((s.holeEvery 1 topId).withSynced none).unverifyAll := by
    simp only [HStore.resetChat, channelResetStoreAll, chan_s0]; rfl
  rw [hl, hm, raised_of_none rfl]
  exact (with_behind_of (show (((s.holeEvery 1 topId).withSynced none).unverifyAll).behind = s.behind from
    (shell_holeEvery s 1 topId).behind)).symm

/-! ### A channel past its answer -/

theorem reset_channelPast (m : Nat → List Space) (s : HStore) (hs : s.raised = s) (T : Nat) :
    L1Call.applyAll m s (writeResetChat (s.resetView T) (.channelPast T [T])).all =
      { (s.resetChat m (.channelPast T [T])).raised with behind := s.behind } := by
  show (s.holeEvery 1 topId).storeUpper m [T] = { (channelResetStoreAll m s (.past T)).raised with behind := s.behind }
  rw [storeUpper_one m (holeEvery_raised hs)]
  simp only [channelResetStoreAll, chan_s0, channelResetTop]
  have hX : ∀ X : HStore, X.behind = s.behind → X.raised = { X.raised with behind := s.behind } := fun X hX => by
    rw [with_behind_of ((raised_behind X).trans hX)]
  refine (hX _ ?_).trans rfl
  rw [behindOp_clearTagsAboveIf _ _ |>.behind_eq, behindOp_clearAboveIf _ _ |>.behind_eq]
  unfold HStore.storeOutAll
  split
  · exact (shell_holeEvery s 1 topId).behind
  · rw [behindOp_storeOutAllFresh m T |>.behind_eq]; exact (shell_holeEvery s 1 topId).behind

/-! ### A confirming chat listed with a top, not past the answer -/

theorem syncOp_removeIn (sp : Space) (lo hi : Nat) : SyncOp (·.removeIn sp lo hi) := by
  intro t y
  by_cases h : sp = Space.main <;> simp [HStore.removeIn, HStore.withHolesIn, HStore.holesIn, h]

theorem syncOp_removeTags (lo hi : Nat) : SyncOp (·.removeTags lo hi) :=
  syncOp_foldl _ (fun sp => syncOp_removeIn sp lo hi) tagSpaces

/-- What a top's store keeps of a store's fields. -/
theorem storeOutAll_fields (m : Nat → List Space) (t : HStore) (T : Nat) :
    (t.storeOutAll m T).synced = t.synced ∧ (t.storeOutAll m T).unverified = t.unverified ∧
      (t.storeOutAll m T).behind = t.behind ∧ (∀ i, i ∈ (t.storeOutAll m T).stored ↔ i ∈ t.stored ∨ i = T) := by
  unfold HStore.storeOutAll
  split
  · rename_i h
    refine ⟨rfl, rfl, rfl, fun i => ⟨Or.inl, fun h' => h'.elim id (fun e => e ▸ List.contains_iff_mem.mp h)⟩⟩
  · have hS := shell_addFanAllIn (t.storeOutFresh T) ((m T).filter (· != Space.main)) (t.anchor + 1) (T - 1)
    refine ⟨hS.synced, hS.unverified, hS.behind, fun i => ?_⟩
    unfold HStore.storeOutAllFresh
    rw [hS.stored]
    simp [HStore.storeOutFresh]

/-- The reset's write of a confirming chat it lists with a top, its stored ids kept to the top: the model's write
without its ghost. -/
def HStore.keepUpTo (t : HStore) (T : Nat) : HStore :=
  { t with stored := t.stored.filter (· ≤ T), unverified := t.unverified.filter (· ≤ T),
           holes := subtractRange t.holes T topId }

/-- The store with what is owed set. -/
def HStore.withBehind (t : HStore) (b : List Nat) : HStore := { t with behind := b }

theorem behindOp_storeOutAll (m : Nat → List Space) (T : Nat) : BehindOp (·.storeOutAll m T) := by
  intro t b
  dsimp only
  unfold HStore.storeOutAll
  have hc : ({ t with behind := b } : HStore).stored = t.stored := rfl
  rw [hc]
  split
  · rfl
  · exact behindOp_storeOutAllFresh m T t b

theorem with_behind_wb {t : HStore} {b b' : List Nat} (h : t.behind = b) :
    ({ t.withBehind b' with behind := b } : HStore) = t := by subst h; rfl

theorem BehindOp.wb {f : HStore → HStore} (hf : BehindOp f) (t : HStore) (b : List Nat) :
    f (t.withBehind b) = (f t).withBehind b := hf t b

theorem SyncOp.ws {f : HStore → HStore} (hf : SyncOp f) (t : HStore) (y : Option Nat) :
    f (t.withSynced y) = (f t).withSynced y := hf t y

theorem behindOp_keepUpTo (T : Nat) : BehindOp (·.keepUpTo T) := fun _ _ => rfl

theorem behindOp_withSynced (y : Option Nat) : BehindOp (·.withSynced y) := fun _ _ => rfl

/-- The model's write of a confirming chat it lists with a top `T` (not past the answer). -/
theorem resetChat_chat_top (m : Nat → List Space) (s : HStore) (T : Nat) (hT1 : 1 ≤ T) :
    s.resetChat m (.chat T [T] false) =
      ((((((s.holeEvery 1 topId).withSynced none).storeOutAll m T).keepUpTo T).withSynced (some T)).removeTags T
        topId).withBehind [] := by
  have hne : (T == 0) = false := by simp; omega
  simp only [HStore.resetChat, hne, Bool.false_eq_true, ite_false]
  show (((((({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } : HStore).addOthersEvery
      1 topId).storeOutAll m T).keepUpTo T).withSynced (some T)).removeTags T topId) = _
  rw [acct_s0]
  have e : ({ s.holeEvery 1 topId with synced := none, behind := [] } : HStore) =
      ((s.holeEvery 1 topId).withSynced none).withBehind [] := rfl
  rw [e, (behindOp_storeOutAll m T).wb, (behindOp_keepUpTo T).wb, (behindOp_withSynced _).wb,
    (behindOp_removeTags T topId).wb]

/-- The store without `ids` (a deletion's rows). -/
def HStore.dropIds (t : HStore) (ids : List Nat) : HStore :=
  { t with stored := t.stored.filter fun i => !ids.contains i, unverified := t.unverified.filter fun i => !ids.contains i }

theorem reset_chat_top (m : Nat → List Space) (s : HStore) (hs : s.raised = s) (hu : ∀ i ∈ s.unverified, i ∈ s.stored)
    (T : Nat) (hT : T ≤ topId) (hT1 : 1 ≤ T) :
    L1Call.applyAll m s (writeResetChat (s.resetView T) (.chat T [T] false)).all =
      { (s.resetChat m (.chat T [T] false)).raised with behind := s.behind } := by
  rw [resetChat_chat_top m s T hT1]
  generalize hH0 : (s.holeEvery 1 topId).withSynced none = H0
  have hH0s : H0.stored = s.stored := by rw [← hH0]; exact (shell_holeEvery s 1 topId).stored
  have hH0u : H0.unverified = s.unverified := by rw [← hH0]; exact (shell_holeEvery s 1 topId).unverified
  have hH0b : H0.behind = s.behind := by rw [← hH0]; exact (shell_holeEvery s 1 topId).behind
  have hH0y : H0.synced = none := by rw [← hH0]; rfl
  obtain ⟨hSy, hSu, hSb, hSs⟩ := storeOutAll_fields m H0 T
  generalize hS1 : H0.storeOutAll m T = S1 at hSy hSu hSb hSs
  have hS1y : S1.synced = none := hSy.trans hH0y
  rw [hH0s] at hSs
  rw [hH0u] at hSu
  -- The model's end, raised, with what is owed as it was.
  have hend : ({ (((((S1.keepUpTo T).withSynced (some T)).removeTags T topId).withBehind []).raised) with
      behind := s.behind } : HStore) = (((S1.keepUpTo T).removeTags T topId).withSynced (some T)).raised := by
    rw [behindOp_raised.wb, (syncOp_removeTags T topId).ws]
    refine with_behind_wb ?_
    rw [raised_behind]
    show ((S1.keepUpTo T).removeTags T topId).behind = s.behind
    rw [(shell_removeTags (S1.keepUpTo T) T topId).behind]
    exact hSb.trans hH0b
  rw [hend]
  -- The moves: the hole, the anchor dropped, the top's store.
  have hpre : L1Call.applyAll m s [.addHoleEverywhere 1 topId, .dropAnchor, .storeUpper [T]] =
      ((S1.clearAboveIf true T).clearTagsAboveIf true T).raised := by
    simp only [L1Call.applyAll, List.foldl_cons, List.foldl_nil, L1Call.apply]
    rw [show ({ s.holeEvery 1 topId with synced := none } : HStore) = H0 from hH0, storeUpper_one m (raised_of_none hH0y), hS1,
      show H0.clearsAbove T = true by simp [HStore.clearsAbove, hH0y]]
  have hmax : max T T = T := Nat.max_self T
  by_cases hab : (s.stored.filter (T < ·)).isEmpty
  · have hall : ∀ i ∈ s.stored, i ≤ T := fun i hi => by
      have : i ∉ s.stored.filter (T < ·) := by rw [List.isEmpty_iff.mp hab]; simp
      simp only [List.mem_filter, hi, true_and, decide_eq_true_eq] at this; omega
    have hS1all : S1.stored.all (· ≤ T) = true := List.all_eq_true.mpr fun i hi => by
      rcases (hSs i).mp hi with h | h
      · simpa using hall i h
      · simp [h]
    have hcalls : (writeResetChat (s.resetView T) (.chat T [T] false)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .storeUpper [T], .setAnchor T] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hab, highest, hmax]
      omega
    rw [hcalls]
    have hkeep : S1.keepUpTo T = { S1 with holes := subtractRange S1.holes T topId } := by
      unfold HStore.keepUpTo
      rw [List.filter_eq_self.2 (fun i hi => by simpa using List.all_eq_true.mp hS1all i hi),
        List.filter_eq_self.2 (fun i hi => by
          rw [hSu] at hi; simpa using hall i (hu i hi))]
    have hclear : (S1.clearAboveIf true T).clearTagsAboveIf true T = (S1.keepUpTo T).removeTags T topId := by
      rw [hkeep]
      show (S1.clearAbove T).clearTagsAbove T = _
      unfold HStore.clearAbove
      rw [if_pos hS1all]
      unfold HStore.clearTagsAbove
      rw [if_pos hS1all]
    have hy : ((S1.keepUpTo T).removeTags T topId).synced = none :=
      ((shell_removeTags _ T topId).synced).trans hS1y
    show L1Call.apply m (L1Call.applyAll m s [.addHoleEverywhere 1 topId, .dropAnchor, .storeUpper [T]]) (.setAnchor T) = _
    rw [hpre, hclear, raised_of_none hy]
    rfl
  · -- The ghost tail: deleted, then the holes from the top up closed.
    obtain ⟨g, hg, hTg⟩ : ∃ g ∈ s.stored, T < g := by
      cases hf : s.stored.filter (T < ·) with
      | nil => rw [hf] at hab; exact absurd rfl hab
      | cons g r =>
        have hm : g ∈ s.stored.filter (T < ·) := by rw [hf]; exact List.mem_cons_self
        simp only [List.mem_filter, decide_eq_true_eq] at hm
        exact ⟨g, hm.1, hm.2⟩
    have hS1all : S1.stored.all (· ≤ T) = false := by
      rw [Bool.eq_false_iff]
      intro h
      have := List.all_eq_true.mp h g ((hSs g).mpr (Or.inl hg))
      simp at this; omega
    have hcalls : (writeResetChat (s.resetView T) (.chat T [T] false)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .storeUpper [T], .deleteAsReceived (s.stored.filter (T < ·)),
          .closeRange ⟨0, 0, 0⟩ T topId, .setAnchor T] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hab, highest, hmax] <;> omega
    rw [hcalls]
    have hclear : (S1.clearAboveIf true T).clearTagsAboveIf true T = S1 := by
      show (S1.clearAbove T).clearTagsAbove T = S1
      unfold HStore.clearAbove
      rw [if_neg (by rw [hS1all]; decide)]
      unfold HStore.clearTagsAbove
      rw [if_neg (by rw [hS1all]; decide)]
    have hcont : ∀ x, ((s.stored.filter (T < ·)).contains x) = (s.stored.contains x && decide (T < x)) := fun x => by
      cases h1 : s.stored.contains x <;> cases h2 : decide (T < x) <;>
        simp_all [List.contains_iff_mem, List.mem_filter]
    have hkeep : ((S1.dropIds (s.stored.filter (T < ·))).removeIn Space.main T topId) = S1.keepUpTo T := by
      simp only [HStore.dropIds, HStore.removeIn, HStore.withHolesIn, HStore.holesIn, if_true, HStore.keepUpTo]
      congr 1
      · refine List.filter_congr fun x hx => ?_
        rw [hcont]
        rcases (hSs x).mp hx with h | h
        · simp only [List.contains_iff_mem.mpr h, h, decide_true, Bool.not_true, Bool.false_or]
          by_cases hx : T < x <;> simp [hx] <;> omega
        · subst h; simp
      · refine List.filter_congr fun x hx => ?_
        rw [hSu] at hx
        rw [hcont]
        simp only [List.contains_iff_mem.mpr (hu x hx), hu x hx, decide_true, Bool.not_true, Bool.false_or]
        by_cases hx' : T < x <;> simp [hx'] <;> omega
    have hy : ((S1.keepUpTo T).removeTags T topId).synced = none :=
      ((shell_removeTags _ T topId).synced).trans hS1y
    show L1Call.apply m (L1Call.apply m (L1Call.apply m
      (L1Call.applyAll m s [.addHoleEverywhere 1 topId, .dropAnchor, .storeUpper [T]])
      (.deleteAsReceived (s.stored.filter (T < ·)))) (.closeRange ⟨0, 0, 0⟩ T topId)) (.setAnchor T) = _
    rw [hpre, hclear, raised_of_none hS1y]
    simp only [L1Call.apply, if_true, HStore.closeRangeWrite, if_neg (show ¬ topId < T by omega)]
    show ((((S1.dropIds (s.stored.filter (T < ·))).removeIn Space.main T topId).removeTags T topId).raised).writeAnchor
      T = _
    rw [hkeep, raised_of_none hy]
    rfl

/-! ### A confirming chat listed with no top, not past the answer (Q4(f)) -/

/-- The store emptied of its rows. -/
def HStore.emptied (t : HStore) : HStore := { t with stored := [], unverified := [] }

theorem dropIds_all (t : HStore) (l : List Nat) (hst : ∀ i ∈ t.stored, i ∈ l) (hu : ∀ i ∈ t.unverified, i ∈ l) :
    t.dropIds l = t.emptied := by
  unfold HStore.dropIds HStore.emptied
  rw [List.filter_eq_nil_iff.2 (fun i hi => by simp [hst i hi]),
    List.filter_eq_nil_iff.2 (fun i hi => by simp [hu i hi])]

theorem emptied_self {t : HStore} (hst : t.stored = []) (hu : t.unverified = []) : t.emptied = t := by
  cases t; simp_all [HStore.emptied]

theorem reset_chat_noTop (m : Nat → List Space) (s : HStore) (hu : ∀ i ∈ s.unverified, i ∈ s.stored)
    (hpos : ∀ i ∈ s.stored, 1 ≤ i) :
    L1Call.applyAll m s (writeResetChat (s.resetView 0) (.chat 0 [] false)).all =
      { (s.resetChat m (.chat 0 [] false)).raised with behind := s.behind } := by
  have hm : s.resetChat m (.chat 0 [] false) = (((s.holeEvery 1 topId).withSynced none).withBehind []).emptied := by
    show HStore.emptied (((({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } :
      HStore).addOthersEvery 1 topId))) = _
    rw [acct_s0]
    rfl
  generalize hH0 : (s.holeEvery 1 topId).withSynced none = H0 at hm
  have hH0s : H0.stored = s.stored := by rw [← hH0]; exact (shell_holeEvery s 1 topId).stored
  have hH0u : H0.unverified = s.unverified := by rw [← hH0]; exact (shell_holeEvery s 1 topId).unverified
  have hH0b : H0.behind = s.behind := by rw [← hH0]; exact (shell_holeEvery s 1 topId).behind
  have hH0y : H0.synced = none := by rw [← hH0]; rfl
  have hE : (H0.withBehind []).emptied.raised = (H0.withBehind []).emptied := raised_of_none hH0y
  rw [hm, hE]
  have hfin : ({ (H0.withBehind []).emptied with behind := s.behind } : HStore) = H0.emptied := by
    show ({ H0.emptied.withBehind [] with behind := s.behind } : HStore) = H0.emptied
    exact with_behind_wb hH0b
  rw [hfin]
  have habove : s.stored.filter (0 < ·) = s.stored := List.filter_eq_self.2 fun i hi => by have := hpos i hi; simp; omega
  by_cases hab : s.stored.isEmpty
  · have hnil : s.stored = [] := List.isEmpty_iff.mp hab
    have hcalls : (writeResetChat (s.resetView 0) (.chat 0 [] false)).all = [.addHoleEverywhere 1 topId, .dropAnchor] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, habove, hnil, highest]
    rw [hcalls]
    show (s.holeEvery 1 topId).withSynced none = _
    rw [hH0, emptied_self (hH0s.trans hnil)]
    cases hv : s.unverified with
    | nil => exact hH0u.trans hv
    | cons x r => exact absurd (hu x (by rw [hv]; exact List.mem_cons_self)) (by rw [hnil]; simp)
  · have hcalls : (writeResetChat (s.resetView 0) (.chat 0 [] false)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .deleteAsReceived s.stored] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, habove, hab, highest]
    rw [hcalls]
    show ((s.holeEvery 1 topId).withSynced none).dropIds s.stored = _
    rw [hH0]
    exact dropIds_all H0 s.stored (fun i hi => by rwa [hH0s] at hi) (fun i hi => by rw [hH0u] at hi; exact hu i hi)

/-! ### A confirming chat past the answer -/

/-- The main history holed from 1 (the reset's hole, before the other spaces). -/
def HStore.resetHoled (s : HStore) : HStore := { s with holes := s.holes ++ uncovered s.holes 1 topId }

/-- The first step of the reset past the answer (nothing owed dropped). -/
theorem past_s0 (s : HStore) :
    (({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none } : HStore).addOthersEvery 1 topId) =
      (s.holeEvery 1 topId).withSynced none := by
  rw [resetHoles_eq]
  exact syncOp_addOthersEvery 1 topId ({ s with holes := s.holes ++ uncovered s.holes 1 topId } : HStore) none

/-- The newest id of a store after a top's store. -/
theorem listMax_with_top {l l' : List Nat} {T : Nat} (h : ∀ i, i ∈ l' ↔ i ∈ l ∨ i = T) :
    listMax l' = some (max ((listMax l).getD 0) T) := by
  have hT : T ∈ l' := (h T).mpr (Or.inr rfl)
  cases hM : listMax l' with
  | none => rw [listMax_none hM] at hT; cases hT
  | some M =>
    congr 1
    have hTM := listMax_ge hM T hT
    rcases (h M).mp (listMax_mem hM) with hl | hl
    · cases hn : listMax l with
      | none => rw [listMax_none hn] at hl; cases hl
      | some n =>
        have h1 := listMax_ge hn M hl
        have h2 := listMax_ge hM n ((h n).mpr (Or.inl (listMax_mem hn)))
        simp only [Option.getD_some]; omega
    · subst hl
      cases hn : listMax l with
      | none => simp
      | some n =>
        have h2 := listMax_ge hM n ((h n).mpr (Or.inl (listMax_mem hn)))
        simp only [Option.getD_some]; omega

theorem reset_chat_past (m : Nat → List Space) (s : HStore) (T : Nat) (hT1 : 1 ≤ T) :
    L1Call.applyAll m s (writeResetChat (s.resetView T) (.chat T [T] true)).all =
      { (s.resetChat m (.chat T [T] true)).raised with behind := s.behind } := by
  have hne : (T == 0) = false := by simp; omega
  generalize hH0 : (s.holeEvery 1 topId).withSynced none = H0
  have hH0s : H0.stored = s.stored := by rw [← hH0]; exact (shell_holeEvery s 1 topId).stored
  have hH0b : H0.behind = s.behind := by rw [← hH0]; exact (shell_holeEvery s 1 topId).behind
  have hH0y : H0.synced = none := by rw [← hH0]; rfl
  obtain ⟨hSy, -, hSb, hSs⟩ := storeOutAll_fields m H0 T
  generalize hS1 : H0.storeOutAll m T = S1 at hSy hSb hSs
  have hS1y : S1.synced = none := hSy.trans hH0y
  rw [hH0s] at hSs
  have hmax := listMax_with_top hSs
  have hm : s.resetChat m (.chat T [T] true) = S1.withSynced (some (max ((listMax s.stored).getD 0) T)) := by
    simp only [HStore.resetChat, hne, ite_true, Bool.false_eq_true, ite_false]
    show (((s.resetHoled.withSynced none).addOthersEvery 1 topId).storeOutAll m T).withSynced
      (some ((listMax (((s.resetHoled.withSynced none).addOthersEvery 1 topId).storeOutAll m T).stored).getD T)) = _
    rw [show (s.resetHoled.withSynced none).addOthersEvery 1 topId = (s.holeEvery 1 topId).withSynced none from
      past_s0 s]
    rw [hH0, hS1, hmax]
    rfl
  rw [hm]
  have hb : (S1.withSynced (some (max ((listMax s.stored).getD 0) T))).raised.behind = s.behind := by
    rw [raised_behind]; exact hSb.trans hH0b
  rw [with_behind_of hb]
  have hx : ∀ x, x = max ((listMax s.stored).getD 0) T →
      L1Call.applyAll m s [.addHoleEverywhere 1 topId, .dropAnchor, .storeRandom [T], .setAnchor x] =
        (S1.withSynced (some (max ((listMax s.stored).getD 0) T))).raised := by
    intro x hx
    simp only [L1Call.applyAll, List.foldl_cons, List.foldl_nil, L1Call.apply]
    rw [show ({ s.holeEvery 1 topId with synced := none } : HStore) = H0 from hH0,
      storeRandom_one m (raised_of_none hH0y), hS1, raised_of_none hS1y, hx]
    rfl
  cases hn : listMax s.stored with
  | none =>
    have hcalls : (writeResetChat (s.resetView T) (.chat T [T] true)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .storeRandom [T], .setAnchor T] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hn, highest, Option.max]
    rw [hcalls]
    have h := hx T (by rw [hn]; simp)
    rw [hn] at h
    exact h
  | some n =>
    have hcalls : (writeResetChat (s.resetView T) (.chat T [T] true)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .storeRandom [T], .setAnchor (max n T)] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hn, highest, Option.max] <;> omega
    rw [hcalls]
    have h := hx (max n T) (by rw [hn]; rfl)
    rw [hn] at h
    exact h

theorem reset_chat_pastNoTop (m : Nat → List Space) (s : HStore) :
    L1Call.applyAll m s (writeResetChat (s.resetView 0) (.chat 0 [] true)).all =
      { (s.resetChat m (.chat 0 [] true)).raised with behind := s.behind } := by
  have hm : s.resetChat m (.chat 0 [] true) =
      ((s.holeEvery 1 topId).withSynced none).withSynced (listMax s.stored) := by
    show ((s.resetHoled.withSynced none).addOthersEvery 1 topId).withSynced
      (listMax ((s.resetHoled.withSynced none).addOthersEvery 1 topId).stored) = _
    rw [show (s.resetHoled.withSynced none).addOthersEvery 1 topId = (s.holeEvery 1 topId).withSynced none from
      past_s0 s, show ((s.holeEvery 1 topId).withSynced none).stored = s.stored from
      (shell_holeEvery s 1 topId).stored]
  rw [hm]
  have hb : (((s.holeEvery 1 topId).withSynced none).withSynced (listMax s.stored)).raised.behind = s.behind := by
    rw [raised_behind]; exact (shell_holeEvery s 1 topId).behind
  rw [with_behind_of hb]
  cases hn : listMax s.stored with
  | none =>
    have hcalls : (writeResetChat (s.resetView 0) (.chat 0 [] true)).all = [.addHoleEverywhere 1 topId, .dropAnchor] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hn, highest, Option.max]
    rw [hcalls, raised_of_none rfl]
    rfl
  | some n =>
    have hcalls : (writeResetChat (s.resetView 0) (.chat 0 [] true)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .setAnchor n] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hn, highest, Option.max]
    rw [hcalls]
    rfl

/-! ### A channel at its answer -/

/-- What a channel's top's store leaves to the close (`channelResetStoreAll`'s `s2`). -/
def HStore.topCleared (t : HStore) (T : Nat) : HStore := (t.clearAbove T).clearTagsAbove T

theorem topCleared_of_all {t : HStore} {T : Nat} (h : t.stored.all (· ≤ T) = true) :
    t.topCleared T = (t.removeIn Space.main T topId).removeTags T topId := by
  unfold HStore.topCleared HStore.clearAbove
  rw [if_pos h]
  unfold HStore.clearTagsAbove
  rw [if_pos h]
  simp only [HStore.removeIn, HStore.withHolesIn, HStore.holesIn, if_true]

theorem topCleared_of_not_all {t : HStore} {T : Nat} (h : t.stored.all (· ≤ T) = false) : t.topCleared T = t := by
  unfold HStore.topCleared HStore.clearAbove
  rw [if_neg (by rw [h]; decide)]
  unfold HStore.clearTagsAbove
  rw [if_neg (by rw [h]; decide)]

theorem topCleared_synced (t : HStore) (T : Nat) : (t.topCleared T).synced = t.synced := by
  unfold HStore.topCleared HStore.clearAbove HStore.clearTagsAbove
  split <;> (try split) <;> first | rfl | exact (shell_removeTags _ T topId).synced

theorem topCleared_stored (t : HStore) (T : Nat) : (t.topCleared T).stored = t.stored := by
  unfold HStore.topCleared HStore.clearAbove HStore.clearTagsAbove
  split <;> (try split) <;> first | rfl | exact (shell_removeTags _ T topId).stored

theorem topCleared_behind (t : HStore) (T : Nat) : (t.topCleared T).behind = t.behind := by
  unfold HStore.topCleared HStore.clearAbove HStore.clearTagsAbove
  split <;> (try split) <;> first | rfl | exact (shell_removeTags _ T topId).behind

/-- The store's top-down raise leaves a store whose anchor is at or above its newest id. -/
theorem raised_of_top {t : HStore} {a T : Nat} (hy : t.synced = some a) (hTa : T ≤ a)
    (hall : ∀ i ∈ t.stored, i ≤ T) : t.raised = t :=
  raised_of_le t hy fun x hx => Nat.le_trans (hall x (listMax_mem hx)) hTa

theorem withSynced_self {t : HStore} {y : Option Nat} (h : t.synced = y) : t.withSynced y = t := by
  subst h; rfl

theorem reset_channelAt (m : Nat → List Space) (s : HStore) (hs : s.raised = s) (T : Nat) (hT : T ≤ topId) :
    L1Call.applyAll m s (writeResetChat (s.resetView T) (.channelAt T [T])).all =
      { (s.resetChat m (.channelAt T [T])).raised with behind := s.behind } := by
  have hm : s.resetChat m (.channelAt T [T]) =
      if ((s.holeEvery 1 topId).storeOutAll m T).stored.all (· ≤ T) then
        (((s.holeEvery 1 topId).storeOutAll m T).topCleared T).withSynced
          ((((s.holeEvery 1 topId).storeOutAll m T).topCleared T).synced.map (min · T))
      else ((s.holeEvery 1 topId).storeOutAll m T).topCleared T := rfl
  have hHr := holeEvery_raised hs
  have hHs : (s.holeEvery 1 topId).stored = s.stored := (shell_holeEvery s 1 topId).stored
  have hHy : (s.holeEvery 1 topId).synced = s.synced := (shell_holeEvery s 1 topId).synced
  have hHb : (s.holeEvery 1 topId).behind = s.behind := (shell_holeEvery s 1 topId).behind
  have hpre : L1Call.applyAll m s [.addHoleEverywhere 1 topId, .storeUpper [T]] =
      ((((s.holeEvery 1 topId).storeOutAll m T).clearAboveIf (s.clearsAbove T) T).clearTagsAboveIf
        (s.clearsAbove T) T).raised := by
    show (s.holeEvery 1 topId).storeUpper m [T] = _
    rw [storeUpper_one m hHr]
    unfold HStore.clearsAbove
    rw [hHy]
  generalize hS1 : (s.holeEvery 1 topId).storeOutAll m T = S1 at hm hpre
  obtain ⟨hSy, -, hSb, hSs⟩ := storeOutAll_fields m (s.holeEvery 1 topId) T
  rw [hS1, hHy] at hSy
  rw [hS1, hHb] at hSb
  rw [hS1, hHs] at hSs
  rw [hm]
  have hmax : max T T = T := Nat.max_self T
  -- What is owed stays as it was.
  have hbeh : ∀ X : HStore, X.behind = s.behind → ({ X.raised with behind := s.behind } : HStore) = X.raised :=
    fun X hX => with_behind_of ((raised_behind X).trans hX)
  have hb2 : (S1.topCleared T).behind = s.behind := (topCleared_behind S1 T).trans hSb
  by_cases hall : S1.stored.all (· ≤ T) = true
  · have hallS : ∀ i ∈ s.stored, i ≤ T := fun i hi => by
      simpa using List.all_eq_true.mp hall i ((hSs i).mpr (Or.inl hi))
    rw [if_pos hall]
    rw [hbeh ((S1.topCleared T).withSynced ((S1.topCleared T).synced.map (min · T))) hb2]
    have hnew : (listMax s.stored).all (· ≤ T) = true := by
      cases hn : listMax s.stored with
      | none => rfl
      | some n => simpa using hallS n (listMax_mem hn)
    cases ha : s.synced with
    | none =>
      have hcalls : (writeResetChat (s.resetView T) (.channelAt T [T])).all =
          [.addHoleEverywhere 1 topId, .storeUpper [T]] := by
        simp [writeResetChat, ResetWrite.all, HStore.resetView, highest, channelClose, ha]
      rw [hcalls, hpre]
      simp only [HStore.clearsAbove, ha]
      rw [topCleared_synced, hSy, ha, show Option.map (fun x => min x T) (none : Option Nat) = none from rfl,
        withSynced_self ((topCleared_synced S1 T).trans (hSy.trans ha))]
      rfl
    | some a =>
      have hy2 : (S1.topCleared T).synced = some a := (topCleared_synced S1 T).trans (hSy.trans ha)
      rw [hy2, show Option.map (fun x => min x T) (some a) = some (min a T) from rfl]
      by_cases hTa : T ≤ a
      · have hS1r : S1.raised = S1 := raised_of_top (hSy.trans ha) hTa fun i hi =>
          by simpa using List.all_eq_true.mp hall i hi
        have hcr : (S1.topCleared T).raised = S1.topCleared T := raised_of_top hy2 hTa fun i hi => by
          rw [topCleared_stored] at hi; simpa using List.all_eq_true.mp hall i hi
        have hca : s.clearsAbove T = false := by simp [HStore.clearsAbove, ha]; omega
        have hclose : L1Call.applyAll m s [.addHoleEverywhere 1 topId, .storeUpper [T], .closeRange ⟨0, 0, 0⟩ T topId] =
            S1.topCleared T := by
          show L1Call.apply m (L1Call.applyAll m s [.addHoleEverywhere 1 topId, .storeUpper [T]])
            (.closeRange ⟨0, 0, 0⟩ T topId) = _
          rw [hpre, hca]
          show (((S1.raised).closeRangeWrite ⟨0, 0, 0⟩ T topId)).raised = _
          rw [hS1r]
          simp only [HStore.closeRangeWrite, if_neg (show ¬ topId < T by omega), if_true]
          rw [← topCleared_of_all hall, hcr]
        by_cases hlt : T < a
        · have hcalls : (writeResetChat (s.resetView T) (.channelAt T [T])).all =
              [.addHoleEverywhere 1 topId, .storeUpper [T], .closeRange ⟨0, 0, 0⟩ T topId, .setAnchor T] := by
            simp [writeResetChat, ResetWrite.all, HStore.resetView, highest, channelClose, ha, hnew, hTa, hlt]
          rw [hcalls]
          show L1Call.apply m (L1Call.applyAll m s [.addHoleEverywhere 1 topId, .storeUpper [T],
            .closeRange ⟨0, 0, 0⟩ T topId]) (.setAnchor T) = _
          rw [hclose, show min a T = T by omega]
          rfl
        · have hcalls : (writeResetChat (s.resetView T) (.channelAt T [T])).all =
              [.addHoleEverywhere 1 topId, .storeUpper [T], .closeRange ⟨0, 0, 0⟩ T topId] := by
            simp [writeResetChat, ResetWrite.all, HStore.resetView, highest, channelClose, ha, hnew, hTa, hlt]
          rw [hcalls, hclose, show min a T = a by omega]
          have hself : (S1.topCleared T).withSynced (some a) = S1.topCleared T := by
            rw [← hy2]; rfl
          rw [hself, hcr]
      · have hcalls : (writeResetChat (s.resetView T) (.channelAt T [T])).all =
            [.addHoleEverywhere 1 topId, .storeUpper [T]] := by
          simp [writeResetChat, ResetWrite.all, HStore.resetView, highest, channelClose, ha, hnew, hTa]
        have hca : s.clearsAbove T = true := by simp [HStore.clearsAbove, ha]; omega
        rw [hcalls, hpre, hca, show min a T = a by omega]
        have hself : (S1.topCleared T).withSynced (some a) = S1.topCleared T := by
          rw [← hy2]; rfl
        rw [hself]
        rfl
  · have hallf : S1.stored.all (· ≤ T) = false := by simpa using hall
    rw [if_neg hall, topCleared_of_not_all hallf, hbeh S1 hSb]
    obtain ⟨g, hg, hTg⟩ : ∃ g ∈ s.stored, T < g := by
      apply Classical.byContradiction
      intro hne
      apply hall
      refine List.all_eq_true.mpr fun i hi => ?_
      rcases (hSs i).mp hi with h | h
      · have : ¬ T < i := fun hlt => hne ⟨i, h, hlt⟩
        simp; omega
      · simp [h]
    have hnew : (listMax s.stored).all (· ≤ T) = false := by
      cases hn : listMax s.stored with
      | none => rw [listMax_none hn] at hg; cases hg
      | some n => have := listMax_ge hn g hg; simp; omega
    have hcalls : (writeResetChat (s.resetView T) (.channelAt T [T])).all =
        [.addHoleEverywhere 1 topId, .storeUpper [T]] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, highest, channelClose, hnew]
    rw [hcalls, hpre]
    have hc : ∀ c : Bool, (S1.clearAboveIf c T).clearTagsAboveIf c T = S1 := fun c => by
      cases c
      · rfl
      · exact topCleared_of_not_all hallf
    rw [hc]

/-! ### A channel the reset moves or gives its first state -/

theorem raised_withSynced (t : HStore) (y : Option Nat) : t.raised.withSynced y = t.withSynced y := by
  obtain ⟨z, hz⟩ := raised_eq t
  rw [hz]; rfl

theorem unverifyAll_raised (t : HStore) : t.raised.unverifyAll = t.unverifyAll.raised := by
  obtain ⟨z, hz⟩ := raised_eq t
  have hs : t.unverifyAll.raised.synced = t.raised.synced :=
    raised_synced_congr (fun _ => Iff.rfl) rfl (fun _ => Iff.rfl)
  obtain ⟨z', hz'⟩ := raised_eq t.unverifyAll
  rw [hz', hz] at hs ⊢
  simp only at hs
  rw [hs]; rfl

/-- What is stored marked unverified, or not. -/
def HStore.markIf (t : HStore) (b : Bool) : HStore := if b then t.unverifyAll else t

theorem markIf_raised (t : HStore) (b : Bool) : t.raised.markIf b = (t.markIf b).raised := by
  cases b
  · rfl
  · exact unverifyAll_raised t

theorem reset_channelMoved (m : Nat → List Space) (s : HStore) (hs : s.raised = s) (T : Nat) (hT : T ≤ topId)
    (fresh storedAny : Bool) (hany : fresh → storedAny = !s.stored.isEmpty) :
    L1Call.applyAll m s (writeResetChat (s.resetView T) (.channelMoved T [T] fresh storedAny)).all =
      { (s.resetChat m (.channelMoved T [T] fresh storedAny)).raised with behind := s.behind } := by
  have hb : (!fresh || storedAny) = (!fresh || !s.stored.isEmpty) := by
    cases fresh
    · rfl
    · rw [hany rfl]
  -- The model.
  have hm : s.resetChat m (.channelMoved T [T] fresh storedAny) =
      (((((s.holeEvery 1 topId).storeOutAll m T).topCleared T).withSynced (some T)).markIf
        (!fresh || !s.stored.isEmpty)).withBehind
          ((((s.holeEvery 1 topId).storeOutAll m T).topCleared T).behind.filter (T < ·)) := by
    cases fresh
    · rfl
    · simp only [HStore.resetChat, ite_true, channelResetStoreAll]
      cases he : s.stored.isEmpty <;> rfl
  have hHr := holeEvery_raised hs
  have hHs : (s.holeEvery 1 topId).stored = s.stored := (shell_holeEvery s 1 topId).stored
  have hHy : (s.holeEvery 1 topId).synced = s.synced := (shell_holeEvery s 1 topId).synced
  have hHb : (s.holeEvery 1 topId).behind = s.behind := (shell_holeEvery s 1 topId).behind
  have hpre : L1Call.applyAll m s [.addHoleEverywhere 1 topId, .storeUpper [T]] =
      ((((s.holeEvery 1 topId).storeOutAll m T).clearAboveIf (s.clearsAbove T) T).clearTagsAboveIf
        (s.clearsAbove T) T).raised := by
    show (s.holeEvery 1 topId).storeUpper m [T] = _
    rw [storeUpper_one m hHr]
    unfold HStore.clearsAbove
    rw [hHy]
  generalize hS1 : (s.holeEvery 1 topId).storeOutAll m T = S1 at hm hpre
  obtain ⟨hSy, -, hSb, hSs⟩ := storeOutAll_fields m (s.holeEvery 1 topId) T
  rw [hS1, hHy] at hSy
  rw [hS1, hHb] at hSb
  rw [hS1, hHs] at hSs
  rw [hm, behindOp_raised.wb]
  generalize hY : (S1.topCleared T).withSynced (some T) = Y
  have hYb : (Y.markIf (!fresh || !s.stored.isEmpty)).raised.behind = s.behind := by
    rw [raised_behind, ← hY]
    cases (!fresh || !s.stored.isEmpty) <;> exact (topCleared_behind S1 T).trans hSb
  rw [with_behind_wb hYb, ← markIf_raised]
  -- The moves, up to the mark.
  have hbase : ∃ pre : List L1Call, (writeResetChat (s.resetView T) (.channelMoved T [T] fresh storedAny)).all =
      pre ++ (if !fresh || !s.stored.isEmpty then [.markUnverifiedAll] else []) ∧ L1Call.applyAll m s pre = Y.raised := by
    have hgen : (writeResetChat (s.resetView T) (.channelMoved T [T] fresh storedAny)).all =
        ([.addHoleEverywhere 1 topId, .storeUpper [T], .setAnchor T] ++ channelClose (s.resetView T) [T] false) ++
          (if !fresh || storedAny then [.markUnverifiedAll] else []) := by
      simp only [writeResetChat, ResetWrite.all, List.isEmpty_cons, Bool.false_eq_true, ite_false, List.nil_append,
        List.append_nil, List.append_assoc, List.cons_append, List.singleton_append]
    rw [hgen, hb]
    refine ⟨_, rfl, ?_⟩
    have hanchor : ∀ X : HStore, L1Call.applyAll m s [.addHoleEverywhere 1 topId, .storeUpper [T]] = X.raised →
        L1Call.applyAll m s [.addHoleEverywhere 1 topId, .storeUpper [T], .setAnchor T] = (X.withSynced (some T)).raised := by
      intro X hX
      show L1Call.apply m (L1Call.applyAll m s [.addHoleEverywhere 1 topId, .storeUpper [T]]) (.setAnchor T) = _
      rw [hX]
      show (X.raised.withSynced (some T)).raised = _
      rw [raised_withSynced]
    have hc0 : ∀ X : HStore, (X.clearAboveIf false T).clearTagsAboveIf false T = X := fun _ => rfl
    have hc1 : ∀ X : HStore, (X.clearAboveIf true T).clearTagsAboveIf true T = X.topCleared T := fun _ => rfl
    by_cases hall : S1.stored.all (· ≤ T) = true
    · have hallS : ∀ i ∈ s.stored, i ≤ T := fun i hi => by
        simpa using List.all_eq_true.mp hall i ((hSs i).mpr (Or.inl hi))
      have hnew : (listMax s.stored).all (· ≤ T) = true := by
        cases hn : listMax s.stored with
        | none => rfl
        | some n => simpa using hallS n (listMax_mem hn)
      cases ha : s.synced with
      | none =>
        have hcl : channelClose (s.resetView T) [T] false = [] := by
          simp [channelClose, HStore.resetView, highest, ha]
        have hca : s.clearsAbove T = true := by simp [HStore.clearsAbove, ha]
        rw [hcl, List.append_nil, ← hY]
        exact hanchor _ (by rw [hpre, hca, hc1])
      | some a =>
        by_cases hTa : T ≤ a
        · have hcl : channelClose (s.resetView T) [T] false = [.closeRange ⟨0, 0, 0⟩ T topId] := by
            simp [channelClose, HStore.resetView, highest, ha, hnew, hTa]
          have hca : s.clearsAbove T = false := by simp [HStore.clearsAbove, ha]; omega
          have hS1r : S1.raised = S1 := raised_of_top (hSy.trans ha) hTa fun i hi =>
            by simpa using List.all_eq_true.mp hall i hi
          have hT1 : (S1.withSynced (some T)).raised = S1.withSynced (some T) :=
            raised_of_top (t := S1.withSynced (some T)) rfl (Nat.le_refl T) fun i hi =>
              by simpa using List.all_eq_true.mp hall i hi
          have h3 := hanchor S1 (by rw [hpre, hca, hc0, hS1r])
          rw [hT1] at h3
          rw [hcl]
          show L1Call.apply m (L1Call.applyAll m s [.addHoleEverywhere 1 topId, .storeUpper [T], .setAnchor T])
            (.closeRange ⟨0, 0, 0⟩ T topId) = _
          rw [h3]
          show ((S1.withSynced (some T)).closeRangeWrite ⟨0, 0, 0⟩ T topId).raised = _
          simp only [HStore.closeRangeWrite, if_neg (show ¬ topId < T by omega), if_true]
          rw [(syncOp_removeIn Space.main T topId).ws, (syncOp_removeTags T topId).ws, ← topCleared_of_all hall, hY]
        · have hcl : channelClose (s.resetView T) [T] false = [] := by
            simp [channelClose, HStore.resetView, highest, ha, hnew, hTa]
          have hca : s.clearsAbove T = true := by simp [HStore.clearsAbove, ha]; omega
          rw [hcl, List.append_nil, ← hY]
          exact hanchor _ (by rw [hpre, hca, hc1])
    · have hallf : S1.stored.all (· ≤ T) = false := by simpa using hall
      obtain ⟨g, hg, hTg⟩ : ∃ g ∈ s.stored, T < g := by
        apply Classical.byContradiction
        intro hne
        apply hall
        refine List.all_eq_true.mpr fun i hi => ?_
        rcases (hSs i).mp hi with h | h
        · have : ¬ T < i := fun hlt => hne ⟨i, h, hlt⟩
          simp; omega
        · simp [h]
      have hnew : (listMax s.stored).all (· ≤ T) = false := by
        cases hn : listMax s.stored with
        | none => rw [listMax_none hn] at hg; cases hg
        | some n => have := listMax_ge hn g hg; simp; omega
      have hcl : channelClose (s.resetView T) [T] false = [] := by
        simp [channelClose, HStore.resetView, highest, hnew]
      have hc : ∀ c : Bool, (S1.clearAboveIf c T).clearTagsAboveIf c T = S1 := fun c => by
        cases c
        · rfl
        · exact topCleared_of_not_all hallf
      rw [hcl, List.append_nil, ← hY, topCleared_of_not_all hallf]
      exact hanchor _ (by rw [hpre, hc])
  obtain ⟨pre, hcalls, hpre'⟩ := hbase
  rw [hcalls]
  simp only [L1Call.applyAll, List.foldl_append] at hpre' ⊢
  rw [hpre']
  cases (!fresh || !s.stored.isEmpty)
  · rfl
  · rfl

/-! ### A ghost top (C4b.2b): deleted while the answer was in flight, so not stored -/

/-- The store kept to the ids up to `T` (the ghost tail deleted). -/
def HStore.cutAbove (t : HStore) (T : Nat) : HStore :=
  { t with stored := t.stored.filter (· ≤ T), unverified := t.unverified.filter (· ≤ T) }

/-- Deleting what is stored above `T` keeps the store to `T`, when every unverified id is stored. -/
theorem dropIds_above (t : HStore) (T : Nat) (hu : ∀ i ∈ t.unverified, i ∈ t.stored) :
    t.dropIds (t.stored.filter (T < ·)) = t.cutAbove T := by
  have hcont : ∀ x, x ∈ t.stored → ((t.stored.filter (T < ·)).contains x) = decide (T < x) := fun x hx => by
    by_cases h : T < x <;> simp [List.mem_filter, hx, h]
  unfold HStore.dropIds HStore.cutAbove
  congr 1
  · refine List.filter_congr fun x hx => ?_
    rw [hcont x hx]; by_cases h : T < x <;> simp [h] <;> omega
  · refine List.filter_congr fun x hx => ?_
    rw [hcont x (hu x hx)]; by_cases h : T < x <;> simp [h] <;> omega

theorem cutAbove_self {t : HStore} {T : Nat} (hst : ∀ i ∈ t.stored, i ≤ T) (hu : ∀ i ∈ t.unverified, i ∈ t.stored) :
    t.cutAbove T = t := by
  unfold HStore.cutAbove
  rw [List.filter_eq_self.2 (fun i hi => by simpa using hst i hi),
    List.filter_eq_self.2 (fun i hi => by simpa using hst i (hu i hi))]

theorem reset_chat_ghost (m : Nat → List Space) (s : HStore) (hu : ∀ i ∈ s.unverified, i ∈ s.stored) (T : Nat)
    (hT1 : 1 ≤ T) :
    L1Call.applyAll m s (writeResetChat (s.resetView T) (.chat T [] false)).all =
      { (s.resetChat m (.chat T [] false)).raised with behind := s.behind } := by
  have hne : (T == 0) = false := by simp; omega
  generalize hH0 : (s.holeEvery 1 topId).withSynced none = H0
  have hH0s : H0.stored = s.stored := by rw [← hH0]; exact (shell_holeEvery s 1 topId).stored
  have hH0u : H0.unverified = s.unverified := by rw [← hH0]; exact (shell_holeEvery s 1 topId).unverified
  have hH0b : H0.behind = s.behind := by rw [← hH0]; exact (shell_holeEvery s 1 topId).behind
  have hH0uu : ∀ i ∈ H0.unverified, i ∈ H0.stored := fun i hi => by rw [hH0u] at hi; rw [hH0s]; exact hu i hi
  have hs0 : accountResetStoreAll m s [] = H0.withBehind [] := by
    show (({ s with holes := s.holes ++ uncovered s.holes 1 topId, synced := none, behind := [] } : HStore).addOthersEvery
      1 topId) = _
    rw [acct_s0, ← hH0]
    rfl
  have hm : s.resetChat m (.chat T [] false) = ((H0.cutAbove T).withSynced (some T)).withBehind [] := by
    simp only [HStore.resetChat, hne, Bool.false_eq_true, ite_false, List.isEmpty_nil, ite_true, accountResetGhostAll]
    rw [hs0]
    rfl
  rw [hm, behindOp_raised.wb]
  have hb : ((H0.cutAbove T).withSynced (some T)).raised.behind = s.behind := by rw [raised_behind]; exact hH0b
  rw [with_behind_wb hb]
  have hend : ∀ X : HStore, X.synced = none → X.writeAnchor T = (X.withSynced (some T)).raised := fun _ _ => rfl
  by_cases hab : (s.stored.filter (T < ·)).isEmpty
  · have hall : ∀ i ∈ s.stored, i ≤ T := fun i hi => by
      have : i ∉ s.stored.filter (T < ·) := by rw [List.isEmpty_iff.mp hab]; simp
      simp only [List.mem_filter, hi, true_and, decide_eq_true_eq] at this; omega
    have hcalls : (writeResetChat (s.resetView T) (.chat T [] false)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .setAnchor T] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hab, highest]
      omega
    rw [hcalls, cutAbove_self (fun i hi => by rw [hH0s] at hi; exact hall i hi) hH0uu]
    show (({ s.holeEvery 1 topId with synced := none } : HStore)).writeAnchor T = _
    rw [show ({ s.holeEvery 1 topId with synced := none } : HStore) = H0 from hH0]
    rfl
  · have hcalls : (writeResetChat (s.resetView T) (.chat T [] false)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .deleteAsReceived (s.stored.filter (T < ·)), .setAnchor T] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hab, highest] <;> omega
    rw [hcalls]
    show (({ s.holeEvery 1 topId with synced := none } : HStore).dropIds (s.stored.filter (T < ·))).writeAnchor T = _
    rw [show ({ s.holeEvery 1 topId with synced := none } : HStore) = H0 from hH0, ← hH0s, dropIds_above H0 T hH0uu]
    rfl

theorem reset_chat_pastGhost (m : Nat → List Space) (s : HStore) (T : Nat) (hT1 : 1 ≤ T) :
    L1Call.applyAll m s (writeResetChat (s.resetView T) (.chat T [] true)).all =
      { (s.resetChat m (.chat T [] true)).raised with behind := s.behind } := by
  have hne : (T == 0) = false := by simp; omega
  have hT0 : T ≠ 0 := by omega
  have hm : s.resetChat m (.chat T [] true) = ((s.holeEvery 1 topId).withSynced none).withSynced
      (some (match listMax s.stored with | some n => max n T | none => T)) := by
    simp only [HStore.resetChat, hne, ite_true, Bool.false_eq_true, ite_false, List.isEmpty_nil]
    show (({ ((s.resetHoled.withSynced none).addOthersEvery 1 topId).withSynced
      (listMax ((s.resetHoled.withSynced none).addOthersEvery 1 topId).stored) with synced := some (match listMax
        (((s.resetHoled.withSynced none).addOthersEvery 1 topId).withSynced
          (listMax ((s.resetHoled.withSynced none).addOthersEvery 1 topId).stored)).stored with
        | some n => max n T | none => T) } : HStore)) = _
    rw [show (s.resetHoled.withSynced none).addOthersEvery 1 topId = (s.holeEvery 1 topId).withSynced none from
      past_s0 s]
    rw [show (((s.holeEvery 1 topId).withSynced none).withSynced (listMax ((s.holeEvery 1 topId).withSynced none).stored)).stored
      = s.stored from (shell_holeEvery s 1 topId).stored]
    rfl
  rw [hm]
  have hb : (((s.holeEvery 1 topId).withSynced none).withSynced
      (some (match listMax s.stored with | some n => max n T | none => T))).raised.behind = s.behind := by
    rw [raised_behind]; exact (shell_holeEvery s 1 topId).behind
  rw [with_behind_of hb]
  cases hn : listMax s.stored with
  | none =>
    have hcalls : (writeResetChat (s.resetView T) (.chat T [] true)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .setAnchor T] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hn, highest, Option.max]
    rw [hcalls]
    rfl
  | some n =>
    have hcalls : (writeResetChat (s.resetView T) (.chat T [] true)).all =
        [.addHoleEverywhere 1 topId, .dropAnchor, .setAnchor (max n T)] := by
      simp [writeResetChat, ResetWrite.all, HStore.resetView, hn, highest, Option.max]
    rw [hcalls]
    rfl

/-- A channel's ghost top past or at its answer: the reset's hole alone (nothing stored at the top to close from). -/
theorem reset_channel_ghostHole (m : Nat → List Space) (s : HStore) (hs : s.raised = s) (T : Nat) (at_ : Bool) :
    L1Call.applyAll m s (writeResetChat (s.resetView T) (if at_ then .channelAt T [] else .channelPast T [])).all =
      { (s.resetChat m (if at_ then .channelAt T [] else .channelPast T [])).raised with behind := s.behind } := by
  have hm : s.resetChat m (if at_ then .channelAt T [] else .channelPast T []) = s.holeEvery 1 topId := by
    cases at_ <;> simp only [HStore.resetChat, List.isEmpty_nil, ite_true, Bool.false_eq_true, ite_false,
      channelResetGhostAll, chan_s0]
  have hcalls : (writeResetChat (s.resetView T) (if at_ then .channelAt T [] else .channelPast T [])).all =
      [.addHoleEverywhere 1 topId] := by
    cases at_ <;> simp [writeResetChat, ResetWrite.all, channelClose, highest]
  rw [hm, hcalls, holeEvery_raised hs, with_behind_of (shell_holeEvery s 1 topId).behind]
  rfl

theorem reset_channelMovedGhost (m : Nat → List Space) (s : HStore) (hs : s.raised = s) (T : Nat)
    (fresh storedAny : Bool) (hany : fresh → storedAny = !s.stored.isEmpty) :
    L1Call.applyAll m s (writeResetChat (s.resetView T) (.channelMoved T [] fresh storedAny)).all =
      { (s.resetChat m (.channelMoved T [] fresh storedAny)).raised with behind := s.behind } := by
  have hb : (!fresh || storedAny) = (!fresh || !s.stored.isEmpty) := by
    cases fresh
    · rfl
    · rw [hany rfl]
  have hHb : (s.holeEvery 1 topId).behind = s.behind := (shell_holeEvery s 1 topId).behind
  have hHr := holeEvery_raised hs
  have hm : s.resetChat m (.channelMoved T [] fresh storedAny) =
      (((s.holeEvery 1 topId).withSynced (some T)).markIf (!fresh || !s.stored.isEmpty)).withBehind
        ((s.holeEvery 1 topId).behind.filter (T < ·)) := by
    cases fresh
    · simp only [HStore.resetChat, List.isEmpty_nil, ite_true, Bool.false_eq_true, ite_false, channelResetGhostAll,
        chan_s0]
      rfl
    · simp only [HStore.resetChat, List.isEmpty_nil, ite_true, channelResetGhostAll, chan_s0]
      cases he : s.stored.isEmpty <;> rfl
  generalize hY : (s.holeEvery 1 topId).withSynced (some T) = Y at hm
  rw [hm, behindOp_raised.wb]
  have hYb : (Y.markIf (!fresh || !s.stored.isEmpty)).raised.behind = s.behind := by
    rw [raised_behind, ← hY]
    cases (!fresh || !s.stored.isEmpty) <;> exact hHb
  rw [with_behind_wb hYb, ← markIf_raised]
  have hcalls : (writeResetChat (s.resetView T) (.channelMoved T [] fresh storedAny)).all =
      [.addHoleEverywhere 1 topId, .setAnchor T] ++ (if !fresh || !s.stored.isEmpty then [.markUnverifiedAll] else []) := by
    rw [← hb]
    simp [writeResetChat, ResetWrite.all, channelClose, highest]
  have hpre : L1Call.applyAll m s [.addHoleEverywhere 1 topId, .setAnchor T] = Y.raised := by
    show (s.holeEvery 1 topId).writeAnchor T = _
    rw [← hY]
    rfl
  rw [hcalls]
  simp only [L1Call.applyAll, List.foldl_append] at hpre ⊢
  rw [hpre]
  cases (!fresh || !s.stored.isEmpty)
  · rfl
  · rfl

/-! ### Every case -/

/-- The account reset's write of one chat (`writeResetChat`), applied call by call to a store the derived anchor's raise
leaves as it is, whose unverified ids are stored and whose ids are positive, is the model's reset of that chat
(`HStore.resetChat`), but for what the chat is owed (`behind`, the model's ghost, which no index write moves), in every
case the model draws (`ResetArgs.Modeled`). -/
theorem writeResetChat_refines (m : Nat → List Space) (s : HStore) (hs : s.raised = s)
    (hu : ∀ i ∈ s.unverified, i ∈ s.stored) (hpos : ∀ i ∈ s.stored, 1 ≤ i) (a : ResetArgs) (ha : a.Modeled s) :
    L1Call.applyAll m s (writeResetChat (s.resetView a.top) a).all =
      { (s.resetChat m a).raised with behind := s.behind } := by
  cases a with
  | unlisted confirms =>
    cases confirms
    · exact reset_unlisted_channel m s hs
    · exact reset_unlisted_confirming m s
  | chat top tops past =>
    obtain ⟨htops | htops, hT⟩ := ha
    · subst htops
      by_cases h0 : top = 0
      · subst h0
        cases past
        · exact reset_chat_noTop m s hu hpos
        · exact reset_chat_pastNoTop m s
      · rw [if_neg h0]
        cases past
        · exact reset_chat_top m s hs hu top hT (by omega)
        · exact reset_chat_past m s top (by omega)
    · subst htops
      by_cases h0 : top = 0
      · subst h0
        cases past
        · exact reset_chat_noTop m s hu hpos
        · exact reset_chat_pastNoTop m s
      · cases past
        · exact reset_chat_ghost m s hu top (by omega)
        · exact reset_chat_pastGhost m s top (by omega)
  | channelPast top tops =>
    obtain ⟨htops | htops, -, -⟩ := ha
    · subst htops
      exact reset_channelPast m s hs top
    · subst htops
      exact reset_channel_ghostHole m s hs top false
  | channelAt top tops =>
    obtain ⟨htops | htops, -, hT⟩ := ha
    · subst htops
      exact reset_channelAt m s hs top hT
    · subst htops
      exact reset_channel_ghostHole m s hs top true
  | channelMoved top tops fresh storedAny =>
    obtain ⟨htops | htops, -, hT, hany⟩ := ha
    · subst htops
      exact reset_channelMoved m s hs top hT fresh storedAny hany
    · subst htops
      exact reset_channelMovedGhost m s hs top fresh storedAny hany
  | channelNoTop => exact reset_channelNoTop m s

end Model
