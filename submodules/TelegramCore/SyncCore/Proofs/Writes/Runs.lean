import Proofs.Writes.Expand

/-!
A fill's commit as the host runs it (phase C4b.1, Task 6): `writeFill`'s steps, each index move applied as it is, the
close and the fill-to-top raise expanded where they run over the views the host reads there (`Runs`). The store it
leaves says what the model's write says of the chat's history (`writeFill_runs_same`, up to `HStore.Same`), whatever
views the host reads, as long as each covers what the store holds when it is read.
-/

namespace Model

open SyncCore SyncCore.History SyncCore.Writes

/-! ### The derived anchor's raise, left where it is -/

theorem MainEq.raisedFixed {a b : HStore} (h : MainEq a b) (hb : b.raised.synced = b.synced) :
    a.raised.synced = a.synced := by
  have := raised_synced_congr (X := b) (Z := a) (fun i => by rw [h.stored]) h.synced (fun i => h.hole i)
  rw [this, hb, h.synced]

theorem hole_iff_holeIn_main (s : HStore) (i : Nat) : s.hole i ↔ s.holeIn Space.main i := by
  simp [HStore.hole, HStore.holeIn, holesIn_main]

theorem raiseTarget_mono_n (holes : List (Nat × Nat)) (a : Nat) {n n' : Nat} (h : n' ≤ n) :
    raiseTarget holes a n' ≤ raiseTarget holes a n := by
  unfold raiseTarget
  cases lowestHoledAbove holes a with
  | none => simpa using h
  | some l => simp only [Option.map_some, Option.getD_some]; omega

/-- With fewer ids stored, the anchor still has nothing to rise to. -/
theorem raisedFixed_of_fewer {t D : HStore} (hfix : t.raised.synced = t.synced) (hsy : D.synced = t.synced)
    (hh : D.holes = t.holes) (hsub : ∀ i ∈ D.stored, i ∈ t.stored) : D.raised.synced = D.synced := by
  cases ha : t.synced with
  | none => exact raised_synced_of_none D (Or.inl (hsy.trans ha))
  | some a =>
    cases hn' : listMax D.stored with
    | none => exact raised_synced_of_none D (Or.inr hn')
    | some n' =>
      obtain ⟨n, hn⟩ : ∃ n, listMax t.stored = some n := by
        cases h : listMax t.stored with
        | none => exact absurd (hsub _ (listMax_mem hn')) (by rw [listMax_none h]; simp)
        | some n => exact ⟨n, rfl⟩
      have ht := raised_synced_of t ha hn
      rw [hfix, ha] at ht
      have hle : n' ≤ n := listMax_ge hn n' (hsub _ (listMax_mem hn'))
      rw [raised_synced_of D (hsy.trans ha) hn', hsy, ha, hh]
      have hm := raiseTarget_mono_n t.holes a hle
      simp only [Option.some.injEq] at ht ⊢
      omega

/-! ### A hole added in one space, on two stores that say the same -/

theorem HStore.Same.holeInIff {a b : HStore} (h : a.Same b) (sp : Space) (i : Nat) : a.holeIn sp i ↔ b.holeIn sp i := by
  rw [← inHoleIn_iff, ← inHoleIn_iff, h.holes]

theorem HStore.Same.addHoleWrite {t s : HStore} (h : t.Same s) (sp : SyncCore.Index.Space) (lo hi : Nat) :
    (t.addHoleWrite sp lo hi).Same (s.addHoleWrite sp lo hi) := by
  refine HStore.Same.ofShell (shell_addHoleWrite t sp lo hi) (shell_addHoleWrite s sp lo hi) h ?_ ?_
  · intro x
    unfold HStore.addHoleWrite
    by_cases h1 : hi < lo
    · rw [if_pos h1, if_pos h1]; exact h.seeded x
    rw [if_neg h1, if_neg h1]
    by_cases h2 : sp = ⟨0, 0, 0⟩
    · rw [if_pos h2, if_pos h2]; apply Bool.eq_iff_iff.mpr; rw [seeded_addAllIn_iff, seeded_addAllIn_iff, h.seeded]
    rw [if_neg h2, if_neg h2]
    by_cases h3 : sp.tag = 0 ∧ sp.custom = 0
    · rw [if_pos h3, if_pos h3]; apply Bool.eq_iff_iff.mpr
      rw [seeded_addFanAllIn_iff, seeded_addFanAllIn_iff, h.seeded, h.reaches]
    · rw [if_neg h3, if_neg h3]; apply Bool.eq_iff_iff.mpr; rw [seeded_addIn_iff, seeded_addIn_iff, h.seeded]
  · intro x i
    unfold HStore.addHoleWrite
    by_cases h1 : hi < lo
    · rw [if_pos h1, if_pos h1]; exact h.holeInIff x i
    rw [if_neg h1, if_neg h1]
    by_cases h2 : sp = ⟨0, 0, 0⟩
    · rw [if_pos h2, if_pos h2, holeIn_addAllIn, holeIn_addAllIn, h.holeInIff]
    rw [if_neg h2, if_neg h2]
    by_cases h3 : sp.tag = 0 ∧ sp.custom = 0
    · rw [if_pos h3, if_pos h3, holeIn_addFanAllIn, holeIn_addFanAllIn, h.holeInIff, h.reaches]
    · rw [if_neg h3, if_neg h3, holeIn_addIn, holeIn_addIn, h.holeInIff]

theorem holeIn_addHoleWrite_of {s : HStore} (sp : SyncCore.Index.Space) (lo hi : Nat) {x : Space} {i : Nat}
    (h : s.holeIn x i) : (s.addHoleWrite sp lo hi).holeIn x i := by
  unfold HStore.addHoleWrite
  by_cases h1 : hi < lo
  · rw [if_pos h1]; exact h
  rw [if_neg h1]
  by_cases h2 : sp = ⟨0, 0, 0⟩
  · rw [if_pos h2]; exact (holeIn_addAllIn _ _ _ _ _ _).mpr (Or.inl h)
  rw [if_neg h2]
  by_cases h3 : sp.tag = 0 ∧ sp.custom = 0
  · rw [if_pos h3]; exact holeIn_addFanAllIn_of _ _ _ h
  · rw [if_neg h3]; exact (holeIn_addIn _ _ _ _ _ _).mpr (Or.inl h)

theorem raisedFixed_addHoleWrite {s : HStore} (hfix : s.raised.synced = s.synced) (sp : SyncCore.Index.Space)
    (lo hi : Nat) : (s.addHoleWrite sp lo hi).raised.synced = (s.addHoleWrite sp lo hi).synced := by
  have hS := shell_addHoleWrite s sp lo hi
  refine raised_synced_of_wider hfix hS.stored hS.synced (fun i hi' => ?_)
  rw [hole_iff_holeIn_main] at hi' ⊢
  exact holeIn_addHoleWrite_of sp lo hi hi'

/-! ### The host's run -/

/-- The host's run of a commit's steps from store `t` to `u`: an index move as it is; a close expanded over the
`CloseView` it reads when it runs (the newest id the space proves, and its holes in I-2's window), a raise over the
`RaiseView` it reads (the anchor, and the main holes it passes), each read off the store as it is then. -/
inductive Runs (m : Nat → List Space) : HStore → List WriteStep → HStore → Prop
  | nil (t : HStore) : Runs m t [] t
  | call {t u : HStore} {rest : List WriteStep} (c : L1Call) :
      Runs m (c.apply m t) rest u → Runs m t (.call c :: rest) u
  | close {t u : HStore} {rest : List WriteStep} (sp : SyncCore.Index.Space) (answer : List Nat) (closed : Nat × Nat)
      (n₀ : Nat) (channel : Bool) (v : CloseView)
      (hpv : v.proven = if sp = ⟨0, 0, 0⟩ then t.proven else t.provenIn m sp.toSpace)
      (hkv : ∀ lo hi, keptWindow v.proven answer closed n₀ = some (lo, hi) →
        ∀ i, Cov v.keptHoles i ↔ t.holeIn sp.toSpace i ∧ lo ≤ i ∧ i ≤ hi) :
      Runs m (L1Call.applyAll m t (expandClose v sp answer closed n₀ channel)) rest u →
      Runs m t (.closeFill sp answer closed n₀ channel :: rest) u
  | raise {t u : HStore} {rest : List WriteStep} (n : Nat) (v : RaiseView) (ha : v.anchor = t.synced)
      (hp : t.anchor + 1 ≤ n → Proper v.passed ∧ ∀ i, Cov v.passed i ↔ t.hole i ∧ t.anchor + 1 ≤ i ∧ i ≤ n) :
      Runs m (L1Call.applyAll m t (expandRaise v n)) rest u → Runs m t (.raiseOverMainHoles n :: rest) u

/-- The steps after a commit's close: re-holes and the fill-to-top raise. -/
def AfterClose : WriteStep → Prop
  | .call (.addHole _ _ _) => True
  | .raiseOverMainHoles _ => True
  | _ => False

theorem runs_afterClose (m : Nat → List Space) :
    ∀ (steps : List WriteStep) {t s u : HStore}, (∀ st ∈ steps, AfterClose st) → t.Same s →
      s.raised.synced = s.synced → Runs m t steps u → u.Same (WriteStep.applyAll m s steps)
  | [], _, _, _, _, hts, _, hr => by cases hr; exact hts
  | st :: rest, t, s, u, hsuf, hts, hfix, hr => by
    have hst := hsuf st (List.mem_cons_self ..)
    have hrest : ∀ x ∈ rest, AfterClose x := fun x hx => hsuf x (List.mem_cons_of_mem _ hx)
    cases hr with
    | call c hr' =>
      cases c with
      | addHole sp lo hi =>
        exact runs_afterClose m rest hrest (hts.addHoleWrite sp lo hi) (raisedFixed_addHoleWrite hfix sp lo hi) hr'
      | _ => simp [AfterClose] at hst
    | close => simp [AfterClose] at hst
    | raise n v ha hp hr' =>
      exact runs_afterClose m rest hrest (expandRaise_same m hts hfix v n ha hp) (raised_raised_synced _) hr'

/-! ### The commit's first steps: the page, then its deletions or its unverified ids, then the close -/

theorem raisedFixed_storeFill (m : Nat → List Space) (s : HStore) (sp : SyncCore.Index.Space) (page : List Nat)
    (closed : Nat × Nat) :
    ((L1Call.storeFill sp page closed).apply m s).raised.synced = ((L1Call.storeFill sp page closed).apply m s).synced := by
  show (s.raised.storePageIn m sp.toSpace page closed).raised.synced = (s.raised.storePageIn m sp.toSpace page closed).synced
  by_cases hm : sp.toSpace = Space.main
  · rw [hm]
    refine (storePageIn_main _ _ _ _).raisedFixed ?_
    unfold HStore.storePage; exact raised_raised_synced _
  · rw [storePageIn_other_below _ _ hm]; exact raised_raised_synced _

theorem seeded_storeFill (m : Nat → List Space) (s : HStore) (sp : SyncCore.Index.Space) (page : List Nat)
    (closed : Nat × Nat) (hm : sp.toSpace ≠ Space.main) :
    ((L1Call.storeFill sp page closed).apply m s).seeded sp.toSpace = true := by
  show (s.raised.storePageIn m sp.toSpace page closed).seeded sp.toSpace = true
  rw [storePageIn_other_below _ _ hm, raised_shell]
  exact (seeded_withHolesIn_iff _ _ _ _).mpr (Or.inr ⟨rfl, hm⟩)

/-- The commit's second step: the confirmation's deletions, or a stale page's unverified ids. -/
def SecondStep : L1Call → Prop
  | .deleteIds _ => True
  | .markUnverified _ => True
  | _ => False

theorem secondStep_keeps (m : Nat → List Space) {c : L1Call} (hc : SecondStep c) {s : HStore}
    (hfix : s.raised.synced = s.synced) :
    (c.apply m s).raised.synced = (c.apply m s).synced ∧ ∀ x, (c.apply m s).seeded x = s.seeded x := by
  cases c with
  | deleteIds ids =>
    refine ⟨raisedFixed_of_fewer hfix rfl rfl (fun i hi => ?_), fun _ => rfl⟩
    exact (List.mem_filter.mp hi).1
  | markUnverified ids =>
    refine ⟨?_, fun _ => rfl⟩
    have := raised_synced_congr (X := s) (Z := (L1Call.markUnverified ids).apply m s) (fun _ => Iff.rfl) rfl
      (fun _ => Iff.rfl)
    rw [this, hfix]; rfl
  | _ => simp [SecondStep] at hc

theorem raisedFixed_closeFill (m : Nat → List Space) {s : HStore} (hfix : s.raised.synced = s.synced)
    (sp : SyncCore.Index.Space) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) (channel : Bool) :
    (WriteStep.apply m s (.closeFill sp answer closed n₀ channel)).raised.synced =
      (WriteStep.apply m s (.closeFill sp answer closed n₀ channel)).synced := by
  show ((s.closeFillIn m sp.toSpace answer closed n₀).markAfter s m sp.toSpace channel answer closed n₀).raised.synced = _
  refine (markAfter_mainEq _ _ _ _ _ _ _ _).raisedFixed ?_
  by_cases hm : sp.toSpace = Space.main
  · rw [hm]
    refine (closeFillIn_main _ _ _ _ _).raisedFixed ?_
    unfold HStore.closeFill; exact raised_raised_synced _
  · exact (closeFillIn_other _ _ hm _ _ _).raisedFixed hfix

theorem runs_commit (m : Nat → List Space) {s u : HStore} (hfix : s.raised.synced = s.synced)
    (sp : SyncCore.Index.Space) (page : List Nat) (c2 : L1Call) (hc2 : SecondStep c2) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) (channel : Bool) (rest : List WriteStep) (hrest : ∀ st ∈ rest, AfterClose st)
    (hth : sp.thread < customBase) (hcu : channel = true → sp.tag = 0 → sp.custom = 0)
    (hr : Runs m s ([.call (.storeFill sp page closed), .call c2, .closeFill sp answer closed n₀ channel] ++ rest) u) :
    u.Same (WriteStep.applyAll m s
      ([.call (.storeFill sp page closed), .call c2, .closeFill sp answer closed n₀ channel] ++ rest)) := by
  cases hr with
  | call _ hr1 =>
  cases hr1 with
  | call _ hr2 =>
  cases hr2 with
  | close _ _ _ _ _ v hpv hkv hr3 =>
  have h1 := raisedFixed_storeFill m s sp page closed
  obtain ⟨h2, hseed2⟩ := secondStep_keeps m hc2 h1
  have hseed : sp.toSpace ≠ Space.main →
      (c2.apply m ((L1Call.storeFill sp page closed).apply m s)).seeded sp.toSpace = true := fun hm => by
    rw [hseed2]; exact seeded_storeFill m s sp page closed hm
  exact runs_afterClose m rest hrest
    (expandClose_same m _ sp answer closed n₀ channel v hth h2 hseed hcu hpv hkv)
    (raisedFixed_closeFill m h2 sp answer closed n₀ channel) hr3

theorem reholeSteps_afterClose (v : FillCommitView) (closed : Nat × Nat) :
    ∀ st ∈ reholeSteps v closed, AfterClose st := by
  intro st hst
  simp only [reholeSteps, List.mem_map] at hst
  obtain ⟨c, hc, rfl⟩ := hst
  simp only [List.mem_append, List.mem_filterMap] at hc
  rcases hc with hc | ⟨i, _, hi⟩
  · split at hc
    · simp only [List.mem_append] at hc
      rcases hc with hc | hc <;> (split at hc <;> simp_all [AfterClose])
    · simp at hc
  · split at hi
    · simp only [Option.some.injEq] at hi; subst hi; trivial
    · simp at hi

theorem topSteps_afterClose (v : FillCommitView) : ∀ st ∈ topSteps v, AfterClose st := by
  intro st hst
  unfold topSteps at hst
  split at hst
  · simp only [List.mem_map] at hst
    obtain ⟨n, _, rfl⟩ := hst; trivial
  · simp at hst

/-- A fill's commit, run by the host over the views it reads where each step runs, leaves a store that says what the
model's write says of the chat's history: its stored, unverified and owed ids, its anchor, its threads' fill marks, its
seeded spaces and every space's covered ids (`writeFill_commit`: the model's commit is that write). The space below
`customBase` and the mark only on a channel's thread space (`hcu`, as Saved Messages' custom tags are no channel's) are
what the host gives. -/
theorem fillSteps_runs_same (m : Nat → List Space) {s u : HStore} (hs : s.raised = s) (v : FillCommitView)
    (closed : Nat × Nat) {steps : List WriteStep}
    (hw : steps = appliedSteps v closed ∨ steps = staleSteps v closed)
    (hth : v.sp.thread < customBase) (hcu : (!v.reconciles) = true → v.sp.tag = 0 → v.sp.custom = 0)
    (hr : Runs m s steps u) : u.Same (WriteStep.applyAll m s steps) := by
  have hfix : s.raised.synced = s.synced := by rw [hs]
  rcases hw with hw | hw
  · subst hw
    unfold appliedSteps at hr ⊢
    rw [List.append_assoc] at hr ⊢
    exact runs_commit m hfix v.sp v.page (.deleteIds v.gone) trivial v.answer closed v.newestAtSend _ _
      (fun st hst => (List.mem_append.mp hst).elim (reholeSteps_afterClose v closed st) (topSteps_afterClose v st))
      hth hcu hr
  · subst hw
    unfold staleSteps at hr ⊢
    exact runs_commit m hfix v.sp v.page (.markUnverified v.page) trivial v.answer closed v.newestAtSend _ (topSteps v)
      (topSteps_afterClose v) hth hcu hr

/-- A fill's commit, run by the host over the views it reads where each step runs, leaves a store that says what the
model's write says of the chat's history (`fillSteps_runs_same`, for the steps `writeFill` decides). -/
theorem writeFill_runs_same (m : Nat → List Space) {s u : HStore} (hs : s.raised = s) (v : FillCommitView)
    (closed : Nat × Nat) {steps : List WriteStep}
    (hw : writeFill v closed = .applied steps ∨ writeFill v closed = .stale steps)
    (hth : v.sp.thread < customBase) (hcu : (!v.reconciles) = true → v.sp.tag = 0 → v.sp.custom = 0)
    (hr : Runs m s steps u) : u.Same (WriteStep.applyAll m s steps) := by
  refine fillSteps_runs_same m hs v closed ?_ hth hcu hr
  unfold writeFill at hw
  split at hw
  · split at hw
    · simp only [reduceCtorEq, false_or, FillOutcome.stale.injEq] at hw
      exact Or.inr hw.symm
    · simp at hw
  · split at hw
    · simp only [FillOutcome.applied.injEq, reduceCtorEq, or_false] at hw
      exact Or.inl hw.symm
    · simp at hw

/-! ### The comments opener's close (C4b.2b) -/

/-- A fill's close with no hole kept below a newer id is the opener's close of its one range. -/
theorem expandClose_noKept (proven : Nat) (sp : SyncCore.Index.Space) (answer : List Nat) (closed : Nat × Nat) (n₀ : Nat)
    (channel : Bool) :
    expandClose ⟨proven, []⟩ sp answer closed n₀ channel =
      writeThreadClose sp (if closed.1 ≤ closed.2 then [closed] else []) answer
        (channel && sp.thread != 0 && sp.tag == 0 && sp.custom == 0) := by
  have hp : closeParts ⟨proven, []⟩ answer closed n₀ = if closed.1 ≤ closed.2 then [closed] else [] := by
    unfold closeParts
    by_cases h : closed.1 ≤ closed.2 <;> simp [SyncCore.Index.notCovered, h]
  unfold expandClose writeThreadClose
  rw [hp]

/-- The opener's close of one range, applied over a store none of whose holes in the fill's space lie in I-2's window,
is the model's close of that range (`WriteStep.closeFill`, `expandClose_same`); each of its calls is C4a's decision
(`L1Call.prims_refines`). -/
theorem writeThreadClose_same (m : Nat → List Space) (s : HStore) (sp : SyncCore.Index.Space) (answer : List Nat)
    (closed : Nat × Nat) (n₀ : Nat) (channel : Bool) (proven : Nat) (hth : sp.thread < customBase)
    (hfix : s.raised.synced = s.synced) (hseed : sp.toSpace ≠ Space.main → s.seeded sp.toSpace = true)
    (hcu : channel = true → sp.tag = 0 → sp.custom = 0)
    (hpv : proven = if sp = ⟨0, 0, 0⟩ then s.proven else s.provenIn m sp.toSpace)
    (hnone : ∀ lo hi, keptWindow proven answer closed n₀ = some (lo, hi) →
      ∀ i, ¬ (s.holeIn sp.toSpace i ∧ lo ≤ i ∧ i ≤ hi)) :
    (L1Call.applyAll m s (writeThreadClose sp (if closed.1 ≤ closed.2 then [closed] else []) answer
      (channel && sp.thread != 0 && sp.tag == 0 && sp.custom == 0))).Same
      (WriteStep.apply m s (.closeFill sp answer closed n₀ channel)) := by
  rw [← expandClose_noKept proven]
  refine expandClose_same m s sp answer closed n₀ channel ⟨proven, []⟩ hth hfix hseed hcu hpv ?_
  intro lo hi hk i
  constructor
  · rintro ⟨h, hh, -⟩
    cases hh
  · intro h
    exact absurd h (hnone lo hi hk i)

end Model
