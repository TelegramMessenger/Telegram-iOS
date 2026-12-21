import Proofs.One.PageRecord

/-!
G's invariant of one chat through a fill's fresh commit (phase C4b.3b-2): `HistoryWorld.commit`'s store, step by step,
as `AnchorOk.commitFresh` (`Proofs/History/Safety.lean`) takes it for history's own world. The page stored with its own
space's hole below it, the anchor raised, the confirmation's gone deleted, the close but for I-2's window, the anchor
raised again; a channel's fill to the top raises it to the page's newest id; a confirming chat's partial close re-holes.
Each lemma takes what the record and the server's log say of the ids it writes as hypotheses over the predicates of
`ChatOk`.
-/

namespace Proofs

open Model SyncCore SyncCore.History

variable {cur mk un cl kn cap : Nat → Prop} {s S : HStore}

/-- More holes, nothing else of the main history changed (a confirming chat's re-holes). -/
theorem ChatOk.wider (ok : ChatOk cur mk un cl kn cap s) {t : HStore} (hst : t.stored = s.stored)
    (hun : t.unverified = s.unverified) (hsy : t.synced = s.synced) (hh : ∀ i, s.hole i → t.hole i) :
    ChatOk cur mk un cl kn cap t := by
  refine ⟨fun i hc hm => ?_, fun i hc hm => ?_, fun i hi hu => ?_, fun a ha => ?_, fun a ha => ?_, ?_, ?_, ?_⟩
  · rw [hst]; exact (ok.made i hc hm).imp id (hh i)
  · rw [hst, hsy]; exact (ok.later i hc hm).imp id (Or.imp (hh i) id)
  · rw [hst] at hi; rw [hun]; exact (ok.ghost i hi hu).imp id (Or.imp id (Or.imp id (hh i)))
  · rw [hsy] at ha; rw [hst]; exact ok.anchored a ha
  · rw [hsy] at ha; rw [hst, hun]; exact ok.above a ha
  · rw [hst]; exact ok.known
  · rw [hsy]; exact ok.capped
  · rw [hsy, hst]; exact ok.top

/-- The page's own-space hole holds an id above the floor, below the closed range and below every id of the page. -/
theorem storePageX_held {page : List Nat} {closed : Nat × Nat} {i : Nat} (hne : page ≠ [])
    (hfl : max s.anchor ((listMax s.stored).getD 0) < i) (hc : i < closed.1) (hbelow : ∀ x ∈ page, i < x) :
    (storePageX s page closed).hole i := by
  cases hh : listMax page with
  | none => exact absurd (listMax_none hh) hne
  | some h =>
    by_cases hch : closed.1 ≤ h
    · exact storePageX_hole_below hh hch hfl hc
    · obtain ⟨lo, hl⟩ : ∃ lo, listMin page = some lo := by
        cases hp : page with
        | nil => exact absurd hp hne
        | cons x rest => exact ⟨_, rfl⟩
      exact storePageX_hole_belowPage hh hl hch hfl (hbelow lo (listMin_mem hl))

/-- The page stored before its raise. A page id is the server's when nothing above the stored pts touches it (`hpage`);
an id the store neither stores nor holes with a page id above it lies below the range the page justifies (inside it the
page or the store has it, `hwin`), so the page's own-space hole covers it. -/
theorem ChatOk.pageStored (ok : ChatOk cur mk un cl kn cap s) {page ids : List Nat} {closed J : Nat × Nat} {next : Nat}
    (hpage : ∀ j ∈ page, j ∈ ids ∧ j < next) (hnew : ∀ j ∈ page, j ∉ s.stored → (un j → cur j ∨ j ∈ s.unverified) ∧ kn j)
    (hids : ∀ i ∈ ids, cur i → i ∈ page)
    (hwin : ∀ i, cur i → i < next → J.1 ≤ i → i ≤ J.2 → i ∈ ids ∨ i ∈ s.stored)
    (hinJ : ∀ i ∈ ids, J.1 ≤ i ∧ i ≤ J.2) (hJ : J.1 ≤ closed.1) (hpos : ∀ i, cur i → 0 < i) :
    ChatOk cur mk un cl kn cap (storePageX s page closed) := by
  have hXs := storePageX_stored s page closed
  have hXsy : (storePageX s page closed).synced = s.synced := rfl
  have hXu : (storePageX s page closed).unverified = s.unverified := rfl
  have hX : ∀ i, i ∈ s.stored → i ∈ (storePageX s page closed).stored := fun i h => (hXs i).mpr (.inl h)
  refine ⟨fun i hc hm => (ok.made i hc hm).imp (hX i) storePageX_hole_of, fun i hc hm => ?_, fun i hi hu => ?_,
    fun a ha i hc hl hm => hX i (ok.anchored a (hXsy ▸ ha) i hc hl hm), fun a ha i hi hl hu => ?_, fun i hi => ?_,
    fun a ha => ok.capped a (hXsy ▸ ha), fun a ha hc => hX a (ok.top a (hXsy ▸ ha) hc)⟩
  · rcases ok.later i hc hm with h1 | h1 | ⟨h1, h2⟩
    · exact .inl (hX i h1)
    · exact .inr (.inl (storePageX_hole_of h1))
    by_cases hx : i ∈ (storePageX s page closed).stored
    · exact .inl hx
    by_cases hfr : ∃ j ∈ page, i < j
    · obtain ⟨j, hj, hij⟩ := hfr
      obtain ⟨hji, hjn⟩ := hpage j hj
      have hiJ : i < J.1 := Nat.lt_of_not_le fun hle => by
        rcases hwin i hc (by omega) hle (by have := (hinJ j hji).2; omega) with h3 | h3
        · exact hx ((hXs i).mpr (.inr (hids i h3 hc)))
        · exact hx (hX i h3)
      have ha : s.anchor < i := by
        cases hsy : s.synced with
        | none => simp only [HStore.anchor, hsy, Option.getD_none]; exact hpos i hc
        | some a => simp only [HStore.anchor, hsy, Option.getD_some]; exact h2 a hsy
      have hm' : (listMax s.stored).getD 0 < i := by
        cases hn : listMax s.stored with
        | none => simp only [Option.getD_none]; exact hpos i hc
        | some n => simp only [Option.getD_some]; exact h1 n (listMax_mem hn)
      refine .inr (.inl (storePageX_held (List.ne_nil_of_mem hj) (by omega) (by omega) fun x hx' => ?_))
      obtain ⟨hxi, _⟩ := hpage x hx'
      have := (hinJ x hxi).1; omega
    · refine .inr (.inr ⟨fun j hj => ?_, fun a ha => h2 a (hXsy ▸ ha)⟩)
      rcases (hXs j).mp hj with hj' | hj'
      · exact h1 j hj'
      · have hne : j ≠ i := fun e => hx (e ▸ hj)
        have : ¬ i < j := fun hlt => hfr ⟨j, hj', hlt⟩
        omega
  · rw [hXu]
    by_cases h0 : i ∈ s.stored
    · exact (ok.ghost i h0 hu).imp id (Or.imp id (Or.imp id storePageX_hole_of))
    · exact ((hnew i (((hXs i).mp hi).resolve_left h0) h0).1 hu).elim (.inr ∘ .inl) .inl
  · rw [hXu]; rw [hXsy] at ha
    by_cases h0 : i ∈ s.stored
    · exact ok.above a ha i h0 hl hu
    · exact ((hnew i (((hXs i).mp hi).resolve_left h0) h0).1 hu).elim (.inr ∘ .inl) .inl
  · by_cases h0 : i ∈ s.stored
    · exact ok.known i h0
    · exact (hnew i (((hXs i).mp hi).resolve_left h0) h0).2

/-- A fill's close but for I-2's window. A server id the close uncovers and the store lacks was made after the answer
(`hlost`): above the newest id the store proves, since below it the window keeps its hole; at the anchor `top` would
store it. A stored id the close uncovers the server lacks is excused (`hnoGhost`: a confirming chat's confirmation
found it gone, a channel's is unverified). -/
theorem ChatOk.closeSkip (ok : ChatOk cur mk un cl kn cap S) {ids : List Nat} {closed : Nat × Nat} {n₀ next : Nat}
    (hlost : ∀ i, cur i → closed.1 ≤ i → i ≤ closed.2 → i ∉ S.stored → next ≤ i ∧ ¬ mk i)
    (hn₀ : n₀ < next) (hids : ∀ i ∈ ids, i < next)
    (hnoGhost : ∀ i ∈ S.stored, un i → closed.1 ≤ i → i ≤ closed.2 → i ∈ S.unverified ∨ cur i ∨ cl i) :
    ChatOk cur mk un cl kn cap { S with holes := closeSkipping S.holes closed (keptBelowNewer S ids closed n₀) } := by
  let Y : HStore := { S with holes := closeSkipping S.holes closed (keptBelowNewer S ids closed n₀) }
  have hYh : ∀ i, Y.hole i ↔ S.hole i ∧ (¬ (closed.1 ≤ i ∧ i ≤ closed.2) ∨
      ∃ lo hi, keptBelowNewer S ids closed n₀ = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi) :=
    fun i => inHole_closeSkipping _ _ _ (fun lo hi hk => keptBelowNewer_window hk) i
  have hin : ∀ i, S.hole i → ¬ Y.hole i → closed.1 ≤ i ∧ i ≤ closed.2 := fun i hh hy =>
    Classical.byContradiction fun hc => hy ((hYh i).mpr ⟨hh, .inl hc⟩)
  have hgone : ∀ i, cur i → S.hole i → ¬ Y.hole i → i ∉ S.stored → ¬ mk i ∧ S.proven ≤ i := by
    intro i hc hh hy hns
    obtain ⟨h1, h2⟩ := hin i hh hy
    obtain ⟨hni, hmk⟩ := hlost i hc h1 h2 hns
    refine ⟨hmk, Nat.le_of_not_lt fun hlt => hy ((hYh i).mpr ⟨hh, .inr ?_⟩)⟩
    refine keptBelowNewer_mem (by omega) ?_ h1 h2 hlt
    cases hm : listMax ids with
    | none => simp only [Option.getD_none]; omega
    | some m => have := hids m (listMax_mem hm); simp only [Option.getD_some]; omega
  refine ⟨fun i hc hm => ?_, fun i hc hm => ?_, fun i hi hu => ?_, ok.anchored, ok.above, ok.known, ok.capped, ok.top⟩
  · rcases ok.made i hc hm with h1 | h1
    · exact .inl h1
    by_cases hy : Y.hole i
    · exact .inr hy
    by_cases hs : i ∈ S.stored
    · exact .inl hs
    exact absurd hm (hgone i hc h1 hy hs).1
  · rcases ok.later i hc hm with h1 | h1 | h1
    · exact .inl h1
    · by_cases hy : Y.hole i
      · exact .inr (.inl hy)
      by_cases hs : i ∈ S.stored
      · exact .inl hs
      obtain ⟨_, hp⟩ := hgone i hc h1 hy hs
      refine .inr (.inr ⟨fun j hj => ?_, fun a ha => ?_⟩)
      · have := stored_le_proven (S := S) hj
        have hne : j ≠ i := fun e => hs (e ▸ hj)
        omega
      · have hle : a ≤ S.proven := by
          have ha' : S.synced = some a := ha
          have := anchor_le_proven S; simp only [HStore.anchor, ha', Option.getD_some] at this; exact this
        have hne : a ≠ i := fun e => hs (by subst e; exact ok.top _ ha hc)
        omega
    · exact .inr (.inr h1)
  · rcases ok.ghost i hi hu with h1 | h1 | h1 | h1
    · exact .inl h1
    · exact .inr (.inl h1)
    · exact .inr (.inr (.inl h1))
    · by_cases hy : Y.hole i
      · exact .inr (.inr (.inr hy))
      obtain ⟨c1, c2⟩ := hin i h1 hy
      rcases hnoGhost i hi hu c1 c2 with h2 | h2 | h2
      · exact .inl h2
      · exact .inr (.inl h2)
      · exact .inr (.inr (.inl h2))

/-- A channel's fill to the top: the anchor raised to the page's newest id `t`. Below `t` what the server made after the
stored pts is stored or held (`hheld`); above it what was made by then is stored (`hanch`) and a stored id the server
lacks is excused (`habove`). -/
theorem ChatOk.raiseTo (ok : ChatOk cur mk un cl kn cap S) {page : List Nat} {t : Nat} (ht : listMax page = some t)
    (hheld : ∀ i, cur i → ¬ mk i → i ≤ t → i ∈ S.stored ∨ S.hole i)
    (hanch : ∀ i, cur i → t < i → S.synced = none → mk i → i ∈ S.stored)
    (habove : ∀ i ∈ S.stored, t < i → un i → i ∈ S.unverified ∨ cur i ∨ cl i)
    (htop : cur t → t ∈ S.stored) (hcap : cap t) :
    ChatOk cur mk un cl kn cap (S.raiseTo page) := by
  unfold HStore.raiseTo
  rw [ht]
  refine ⟨ok.made, fun i hc hm => ?_, ok.ghost, fun a ha i hc hl hm => ?_, fun a ha i hi hl hu => ?_, ok.known,
    fun a ha => ?_, fun a ha hc => ?_⟩
  · rcases ok.later i hc hm with h1 | h1 | ⟨h1, h2⟩
    · exact .inl h1
    · exact .inr (.inl h1)
    by_cases hit : i ≤ t
    · exact (hheld i hc hm hit).imp id .inl
    · refine .inr (.inr ⟨h1, fun a ha => ?_⟩)
      simp only [Option.some.injEq] at ha; subst ha
      have : S.anchor < i := by
        cases hsy : S.synced with
        | none => simp only [HStore.anchor, hsy, Option.getD_none]; omega
        | some a0 => simp only [HStore.anchor, hsy, Option.getD_some]; exact h2 a0 hsy
      omega
  · simp only [Option.some.injEq] at ha; subst ha
    cases hsy : S.synced with
    | none => exact hanch i hc (by omega) hsy hm
    | some a0 =>
      have : S.anchor = a0 := by simp [HStore.anchor, hsy]
      exact ok.anchored a0 hsy i hc (by omega) hm
  · simp only [Option.some.injEq] at ha; subst ha; exact habove i hi (by omega) hu
  · simp only [Option.some.injEq] at ha; subst ha
    by_cases hta : S.anchor ≤ t
    · exact ⟨t, hcap, by omega⟩
    · cases hsy : S.synced with
      | none => simp [HStore.anchor, hsy] at hta
      | some a0 =>
        obtain ⟨m, hm, hle⟩ := ok.capped a0 hsy
        have : S.anchor = a0 := by simp [HStore.anchor, hsy]
        exact ⟨m, hm, by omega⟩
  · simp only [Option.some.injEq] at ha; subst ha
    by_cases hta : S.anchor ≤ t
    · rw [show max S.anchor t = t by omega] at hc ⊢; exact htop hc
    · cases hsy : S.synced with
      | none => simp [HStore.anchor, hsy] at hta
      | some a0 =>
        have e : S.anchor = a0 := by simp [HStore.anchor, hsy]
        rw [show max S.anchor t = a0 by omega] at hc ⊢; exact ok.top a0 hsy hc

/-! ### The fresh commit -/

variable {log : List LogEntry} {mine : Nat → Prop} {P : Nat} {sm : Nat → List Space}

/-- A fill's fresh commit of its main history (`HistoryWorld.commit` under `closeOk`), as the host writes it: the
commit, the re-holes, the fill to the top, the write's raise. `page` its ids but the ones the app's process heard deleted
that are neither stored nor the server's; `hghost` the guard's word on a confirming chat (a stored id the server lacks
inside the closed range was found gone), `hmark` a channel's `marked`. -/
theorem ChatG.commitFresh (g : ChatG log cur mine cl P h) (L : ChatLog log cur mine) {F : Nat × Nat}
    {heard : Nat → Prop} {n : Nat} {c : Bool} {a : PageRec} (r : RecG log cur mine cl heard P n c h sm a) (hg1 : a.gaps = 1)
    (hsh : PageRec.Shaped a) {closed : Nat × Nat} (hJ1 : a.justified.1 ≤ closed.1) (hJ2 : closed.2 ≤ a.justified.2)
    {page : List Nat} (hpg : ∀ j, j ∈ page ↔ j ∈ a.ids ∧ ¬ (heard j ∧ j ∉ h.stored ∧ ¬ cur j))
    (hghost : ∀ i ∈ h.stored, Ghost log cur cl P h i → closed.1 ≤ i → i ≤ closed.2 → i ∈ a.gone.getD [])
    (w : HistoryWorld) (hsp : a.entry.sp = Space.main) {ch : Bool} (hrc : w.reconciles a.entry.key.peer = !ch)
    (hlow : ch = true → ∀ i ∈ a.ids, closed.1 ≤ i)
    (hmark : ch = true → ∀ i ∈ h.stored, StillAt log P i → cur i ∨ i ∈ h.unverified)
    (m : Nat → List Space) (hmain : ∀ i, Space.main ∈ sm i) :
    ChatG log cur mine cl P (w.fillToTop a page ((commitStoreIn m Space.main ch h page (a.gone.getD []) a.ids closed
      a.newest).reholeAfter Space.main ch F closed [])).raised := by
  have hpos : ∀ i, cur i → 0 < i := fun i hc => (L.hreal i (L.curMade i hc)).1
  have hG : ∀ i ∈ a.gone.getD [], ¬ cur i := by
    intro i hi
    cases hgo : a.gone with
    | none => rw [hgo] at hi; cases hi
    | some g' => rw [hgo] at hi; exact r.gone hg1 g' hgo i hi
  generalize a.gone.getD [] = G at hghost hG ⊢
  have hinJ : ∀ i ∈ a.ids, a.justified.1 ≤ i ∧ i ≤ a.justified.2 := fun i hi => by
    have := r.inJust hsh i hi; simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at this; exact this
  have hpage1 : ∀ j ∈ page, j ∈ a.ids ∧ j < a.next := fun j hj => ⟨((hpg j).mp hj).1, r.below j ((hpg j).mp hj).1⟩
  have hpageN : ∀ j ∈ page, j ∉ h.stored → (StillAt log P j → cur j) ∧ (mine j ∧ Made log j) := by
    intro j hj hns
    obtain ⟨hid, hnd⟩ := (hpg j).mp hj
    refine ⟨fun hs => ?_, r.known j (.inl hid)⟩
    rcases r.ids hg1 j hid with h1 | h1 | h1
    · exact h1
    · exact Classical.byContradiction fun hc => hnd ⟨h1, hns, hc⟩
    · exact absurd hs h1
  have hids : ∀ i ∈ a.ids, cur i → i ∈ page := fun i hi hc => (hpg i).mpr ⟨hi, fun h' => h'.2.2 hc⟩
  have hwin : ∀ i, cur i → i < a.next → a.justified.1 ≤ i → i ≤ a.justified.2 → i ∈ a.ids :=
    fun i hc hl h1 h2 => r.window hsh i hc (hsp ▸ hmain i) (by simp only [inRange, Bool.and_eq_true, decide_eq_true_eq]; omega) hl
  -- A: the page stored, its raise
  have hA : ChatG log cur mine cl P (storePageX h page closed) :=
    g.pageStored hpage1 (fun j hj hns => ⟨fun hs => .inl ((hpageN j hj hns).1 hs), (hpageN j hj hns).2⟩) hids (fun i hc hl h1 h2 => .inl (hwin i hc hl h1 h2)) hinJ hJ1 hpos
  have hXs := storePageX_stored h page closed
  -- B: the gone deleted
  let S2 : HStore := { (storePageX h page closed).raised with
    stored := (storePageX h page closed).raised.stored.filter (fun i => !G.contains i),
    unverified := (storePageX h page closed).raised.unverified.filter (fun i => !G.contains i) }
  have hS2s : ∀ i, i ∈ S2.stored ↔ (i ∈ h.stored ∨ i ∈ page) ∧ i ∉ G := fun i => by
    simp only [S2, List.mem_filter, raised_stored, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not]
    rw [hXs]
  have hS2u : ∀ i, i ∈ S2.unverified ↔ i ∈ h.unverified ∧ i ∉ G := fun i => by
    simp [S2, storePageX, List.mem_filter]
  have hS2h : ∀ i, S2.hole i ↔ (storePageX h page closed).hole i := fun i => by simp [S2, HStore.hole]
  have hB : ChatG log cur mine cl P S2 :=
    ChatOk.drop (ChatG.raised hA) hG (fun _ hx => .inl hx) (fun i => by simp [S2, List.mem_filter])
      (fun i => by simp [S2, List.mem_filter]) rfl rfl
  have hkeep : ∀ i, cur i → i ∈ h.stored ∨ i ∈ page → i ∈ S2.stored := fun i hc h' =>
    (hS2s i).mpr ⟨h', fun hg => hG i hg hc⟩
  -- C: the close but for I-2's window, its raise
  have hC := hB.closeSkip (ids := a.ids) (closed := closed) (n₀ := a.newest) (next := a.next)
    (fun i hc h1 h2 hns => by
      have hnl : a.next ≤ i := Nat.le_of_not_lt fun hlt =>
        hns (hkeep i hc (.inr (hids i (hwin i hc hlt (by omega) (by omega)) hc)))
      exact ⟨hnl, fun hm => hns (hkeep i hc (.inl (r.after hg1 i hc hnl hm)))⟩)
    r.newest r.below
    (fun i hi hu h1 h2 => by
      obtain ⟨hhp, hng⟩ := (hS2s i).mp hi
      by_cases hc : cur i
      · exact .inr (.inl hc)
      by_cases hcl : cl i
      · exact .inr (.inr hcl)
      have hh : i ∈ h.stored := by
        rcases hhp with hh | hp
        · exact hh
        · exact Classical.byContradiction fun h0 => hc ((hpageN i hp h0).1 hu)
      by_cases huv : i ∈ h.unverified
      · exact .inl ((hS2u i).mpr ⟨huv, hng⟩)
      · exact absurd (hghost i hh ⟨hc, hu, huv, hcl⟩ h1 h2) hng)
  have hD := hC.raised fun _ hk => hk.2
  let Y : HStore := { S2 with holes := closeSkipping S2.holes closed (keptBelowNewer S2 a.ids closed a.newest) }
  have hYh : ∀ i, Y.hole i ↔ S2.hole i ∧ (¬ (closed.1 ≤ i ∧ i ≤ closed.2) ∨
      ∃ lo hi, keptBelowNewer S2 a.ids closed a.newest = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi) :=
    fun i => inHole_closeSkipping _ _ _ (fun lo hi hk => keptBelowNewer_window hk) i
  have hcommit : commitStore h page G a.ids closed a.newest = Y.raised := rfl
  -- D: the re-holes
  let R0 := Y.raised.reholeAfter Space.main ch F closed []
  have hE : ChatG log cur mine cl P R0 :=
    hD.wider (reholeAfter_stored _ _ _ _ _ _) (reholeAfter_unverified _ _ _ _ _ _) (reholeAfter_synced _ _ _ _ _ _)
      (fun i hh => reholeAfter_hole _ _ _ _ _ _ i hh)
  have eR : MainEq ((commitStoreIn m Space.main ch h page G a.ids closed a.newest).reholeAfter Space.main ch F
      closed []) R0 := by
    have := MainEq.reholeAfter (commitStoreIn_main m ch h page G a.ids closed a.newest) Space.main ch F closed []
    rw [hcommit] at this; exact this
  generalize hRd : (commitStoreIn m Space.main ch h page G a.ids closed a.newest).reholeAfter Space.main ch F
    closed [] = R at eR ⊢
  have hR : ChatG log cur mine cl P R := hE.congr eR
  have hRs : ∀ i, i ∈ R.stored ↔ i ∈ S2.stored := fun i => by rw [eR.stored]; simp [R0, Y]
  have hRu : ∀ i, i ∈ R.unverified ↔ i ∈ S2.unverified := fun i => by rw [eR.unverified]; simp [R0, Y]
  have hRh : ∀ i, Y.hole i → R.hole i := fun i hy =>
    (eR.hole i).mpr (reholeAfter_hole _ _ _ _ _ _ i (by simpa [HStore.hole] using hy))
  -- E: the fill to the top, the write's raise
  refine ChatG.raised (ChatOk.congr ?_ (fillToTop_main w hsp page R))
  unfold HistoryWorld.fillToTopMain
  split
  · rename_i hcond
    simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq] at hcond
    obtain ⟨hrec, htopId⟩ := hcond
    have hch : ch = true := by rw [hrc] at hrec; simpa using hrec
    cases ht : listMax page with
    | none => unfold HStore.raiseTo; rw [ht]; exact hR
    | some t =>
      have htp := listMax_mem ht
      obtain ⟨hti, htn⟩ := hpage1 t htp
      refine hR.raiseTo ht (fun i hc hm hit => ?_) (fun i hc hti' _ hm => ?_) (fun i hi hti' hu => ?_)
        (fun hc => (hRs t).mpr (hkeep t hc (.inr htp))) ?_
      · by_cases hJ : a.justified.1 ≤ i
        · exact .inl ((hRs i).mpr (hkeep i hc (.inr (hids i (hwin i hc (by omega) hJ (by have := (hinJ t hti).2; omega)) hc))))
        · rcases hA.later i hc hm with h1 | h1 | ⟨h1, _⟩
          · exact .inl ((hRs i).mpr (hkeep i hc ((hXs i).mp h1)))
          · exact .inr (hRh i ((hYh i).mpr ⟨(hS2h i).mpr h1, .inl fun hin => hJ (by omega)⟩))
          · have := h1 t ((hXs t).mpr (.inr htp)); omega
      · have hct := hlow hch t hti
        have hiT : i ≤ a.justified.2 := by rw [htopId]; exact (L.hreal i (L.curMade i hc)).2
        by_cases hnl : i < a.next
        · have := listMax_ge ht i (hids i (hwin i hc hnl (by omega) hiT) hc); omega
        · exact (hRs i).mpr (hkeep i hc (.inl (r.after hg1 i hc (by omega) hm)))
      · rw [hRs] at hi
        obtain ⟨hhp, hng⟩ := (hS2s i).mp hi
        by_cases h0 : i ∈ h.stored
        · rcases hmark hch i h0 hu with h1 | h1
          · exact .inr (.inl h1)
          · exact .inl ((hRu i).mpr ((hS2u i).mpr ⟨h1, hng⟩))
        · exact .inr (.inl ((hpageN i (hhp.resolve_left h0) h0).1 hu))
      · exact (r.known t (.inl hti)).2
  · exact hR

/-- What the fresh commit leaves of the store's ids: what was stored and the page but the gone, what was unverified but
the gone; it drops no anchor. -/
theorem commitFresh_store (h : HStore) (w : HistoryWorld) (a : PageRec) (page G : List Nat) (closed : Nat × Nat) {F : Nat × Nat}
    (hsp : a.entry.sp = Space.main) (ch : Bool) (m : Nat → List Space) :
    let Z := (w.fillToTop a page ((commitStoreIn m Space.main ch h page G a.ids closed a.newest).reholeAfter Space.main
      ch F closed [])).raised
    (∀ i, i ∈ Z.stored ↔ (i ∈ h.stored ∨ i ∈ page) ∧ i ∉ G) ∧ (∀ i, i ∈ Z.unverified ↔ i ∈ h.unverified ∧ i ∉ G) ∧
      (Z.synced = none → h.synced = none) := by
  intro Z
  have e1 := commitStoreIn_main m ch h page G a.ids closed a.newest
  have hXs := storePageX_stored h page closed
  refine ⟨fun i => ?_, fun i => ?_, fun hz => ?_⟩
  · simp only [Z, raised_stored, fillToTop_stored, reholeAfter_stored, e1.stored, commitStore, HStore.closeFill,
      storePage_eq, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not]
    rw [hXs]
  · simp only [Z, raised_unverified, fillToTop_unverified, reholeAfter_unverified, e1.unverified, commitStore,
      HStore.closeFill, storePage_eq, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not]
    simp [storePageX]
  · have h1 := raised_synced_none hz
    rw [(fillToTop_main w hsp page _).synced] at h1
    unfold HistoryWorld.fillToTopMain at h1
    have h2 : ((commitStoreIn m Space.main ch h page G a.ids closed a.newest).reholeAfter Space.main ch F closed
        []).synced = none := by
      split at h1
      · unfold HStore.raiseTo at h1
        split at h1
        · simp at h1
        · exact h1
      · exact h1
    rw [reholeAfter_synced, e1.synced] at h2
    have h3 := raised_synced_none (s := { ((storePageX h page closed).raised) with
      stored := (storePageX h page closed).raised.stored.filter (fun i => !G.contains i),
      unverified := (storePageX h page closed).raised.unverified.filter (fun i => !G.contains i),
      holes := _ }) h2
    exact raised_synced_none (s := storePageX h page closed) h3

/-- More ids unverified, nothing else of the main history changed. -/
theorem ChatOk.moreUnverified (ok : ChatOk cur mk un cl kn cap s) {t : HStore} (hst : t.stored = s.stored)
    (hho : t.holes = s.holes) (hsy : t.synced = s.synced) (hu : ∀ i ∈ s.unverified, i ∈ t.unverified) :
    ChatOk cur mk un cl kn cap t := by
  have hh : ∀ i, t.hole i ↔ s.hole i := fun i => by simp [HStore.hole, hho]
  refine ⟨fun i hc hm => ?_, fun i hc hm => ?_, fun i hi hv => ?_, fun a ha => ?_, fun a ha i hi hl hv => ?_, ?_, ?_, ?_⟩
  · rw [hst, hh]; exact ok.made i hc hm
  · rw [hst, hsy, hh]; exact ok.later i hc hm
  · rw [hst] at hi; rw [hh]; exact (ok.ghost i hi hv).imp (hu i) id
  · rw [hsy] at ha; rw [hst]; exact ok.anchored a ha
  · rw [hsy] at ha; rw [hst] at hi; exact (ok.above a ha i hi hl hv).imp (hu i) id
  · rw [hst]; exact ok.known
  · rw [hsy]; exact ok.capped
  · rw [hsy, hst]; exact ok.top

/-- A channel's commit of a page sent before a gap (`staleCloseOk`): its ids not deleted since stored and unverified,
its range closed (below the record's `next`, so the page or the store holds every server id of it), the fill to the top,
the write's raise. -/
theorem ChatG.commitStale (g : ChatG log cur mine cl P h) (L : ChatLog log cur mine)
    {heard : Nat → Prop} {n : Nat} {a : PageRec} (r : RecG log cur mine cl heard P n false h sm a)
    (hsh : PageRec.Shaped a) {closed : Nat × Nat} (hJ1 : a.justified.1 ≤ closed.1) (hJ2 : closed.2 ≤ a.justified.2)
    (hcn : closed.2 < a.next) (hlow : ∀ i ∈ a.ids, closed.1 ≤ i)
    {page : List Nat} (hpg : ∀ j ∈ page, j ∈ a.ids) (hids : ∀ i ∈ a.ids, cur i → i ∈ page)
    (w : HistoryWorld) (hsp : a.entry.sp = Space.main)
    (hmark : ∀ i ∈ h.stored, StillAt log P i → cur i ∨ i ∈ h.unverified) (m : Nat → List Space)
    (hmain : ∀ i, Space.main ∈ sm i) :
    ChatG log cur mine cl P (w.fillToTop a page (staleStoreIn m Space.main true h page page a.ids closed a.newest)).raised := by
  have hpos : ∀ i, cur i → 0 < i := fun i hc => (L.hreal i (L.curMade i hc)).1
  have hinJ : ∀ i ∈ a.ids, a.justified.1 ≤ i ∧ i ≤ a.justified.2 := fun i hi => by
    have := r.inJust hsh i hi; simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at this; exact this
  have hpage1 : ∀ j ∈ page, j ∈ a.ids ∧ j < a.next := fun j hj => ⟨hpg j hj, r.below j (hpg j hj)⟩
  have hwin : ∀ i, cur i → i < a.next → a.justified.1 ≤ i → i ≤ a.justified.2 → i ∈ a.ids :=
    fun i hc hl h1 h2 => r.window hsh i hc (hsp ▸ hmain i) (by simp only [inRange, Bool.and_eq_true, decide_eq_true_eq]; omega) hl
  -- the page's ids unverified first: the page stored onto that
  let h' : HStore := { h with unverified := h.unverified ++ page }
  have g' : ChatG log cur mine cl P h' :=
    g.moreUnverified rfl rfl rfl fun i hi => List.mem_append_left _ hi
  have hA : ChatG log cur mine cl P (storePageX h' page closed) :=
    g'.pageStored hpage1 (fun j hj _ => ⟨fun _ => .inr (List.mem_append_right _ hj), r.known j (.inl (hpg j hj))⟩)
      (fun i hi hc => hids i hi hc) (fun i hc hl h1 h2 => .inl (hwin i hc hl h1 h2)) hinJ hJ1 hpos
  have hXs := storePageX_stored h' page closed
  let S2 : HStore := { (storePageX h page closed).raised with
    unverified := (storePageX h page closed).raised.unverified ++ page }
  have hS2 : S2 = (storePageX h' page closed).raised := by
    rw [show storePageX h' page closed = { storePageX h page closed with unverified := h.unverified ++ page } from rfl,
      raised_withUnverified]
    simp [S2, storePageX]
  have hS2s : ∀ i, i ∈ S2.stored ↔ i ∈ h.stored ∨ i ∈ page := fun i => by rw [hS2, raised_stored]; exact hXs i
  have hS2u : ∀ i, i ∈ S2.unverified ↔ i ∈ h.unverified ∨ i ∈ page := fun i => by simp [S2, storePageX]
  have hB : ChatG log cur mine cl P S2 := by rw [hS2]; exact ChatG.raised hA
  have hkeep : ∀ i, i ∈ h.stored ∨ i ∈ page → i ∈ S2.stored := fun i h' => (hS2s i).mpr h'
  have hC := hB.closeSkip (ids := a.ids) (closed := closed) (n₀ := a.newest) (next := a.next)
    (fun i hc h1 h2 hns => absurd (hkeep i (.inr (hids i (hwin i hc (by omega) (by omega) (by omega)) hc))) hns)
    r.newest r.below
    (fun i hi hu _ _ => by
      rcases (hS2s i).mp hi with h0 | hp
      · rcases hmark i h0 hu with h1 | h1
        · exact .inr (.inl h1)
        · exact .inl ((hS2u i).mpr (.inl h1))
      · exact .inl ((hS2u i).mpr (.inr hp)))
  have hD := hC.raised fun _ hk => hk.2
  let Y : HStore := { S2 with holes := closeSkipping S2.holes closed (keptBelowNewer S2 a.ids closed a.newest) }
  have hYh : ∀ i, Y.hole i ↔ S2.hole i ∧ (¬ (closed.1 ≤ i ∧ i ≤ closed.2) ∨
      ∃ lo hi, keptBelowNewer S2 a.ids closed a.newest = some (lo, hi) ∧ lo ≤ i ∧ i ≤ hi) :=
    fun i => inHole_closeSkipping _ _ _ (fun lo hi hk => keptBelowNewer_window hk) i
  have hS2h : ∀ i, S2.hole i ↔ (storePageX h' page closed).hole i := fun i => by rw [hS2]; simp [HStore.hole]
  have eR : MainEq (staleStoreIn m Space.main true h page page a.ids closed a.newest) Y.raised :=
    staleStoreIn_main m true h page page a.ids closed a.newest
  generalize staleStoreIn m Space.main true h page page a.ids closed a.newest = R at eR ⊢
  have hR : ChatG log cur mine cl P R := hD.congr eR
  have hRs : ∀ i, i ∈ R.stored ↔ i ∈ S2.stored := fun i => by rw [eR.stored]; simp [Y]
  have hRu : ∀ i, i ∈ R.unverified ↔ i ∈ S2.unverified := fun i => by rw [eR.unverified]; simp [Y]
  have hRh : ∀ i, Y.hole i → R.hole i := fun i hy => (eR.hole i).mpr (by simpa [HStore.hole] using hy)
  have hRsy : R.synced = none → h.synced = none := fun hz => by
    rw [eR.synced] at hz
    have h3 := raised_synced_none (s := Y) hz
    rw [show Y.synced = S2.synced from rfl, hS2] at h3
    exact raised_synced_none (s := storePageX h' page closed) h3
  refine ChatG.raised (ChatOk.congr ?_ (fillToTop_main w hsp page R))
  unfold HistoryWorld.fillToTopMain
  split
  · rename_i hcond
    simp only [Bool.and_eq_true, Bool.not_eq_true', beq_iff_eq] at hcond
    obtain ⟨_, htopId⟩ := hcond
    cases ht : listMax page with
    | none => unfold HStore.raiseTo; rw [ht]; exact hR
    | some t =>
      have htp := listMax_mem ht
      obtain ⟨hti, htn⟩ := hpage1 t htp
      refine hR.raiseTo ht (fun i hc hm hit => ?_) (fun i hc hti' hsy hm => ?_) (fun i hi hti' hu => ?_)
        (fun _ => (hRs t).mpr (hkeep t (.inr htp))) ?_
      · by_cases hJ : a.justified.1 ≤ i
        · exact .inl ((hRs i).mpr (hkeep i (.inr (hids i (hwin i hc (by omega) hJ (by have := (hinJ t hti).2; omega)) hc))))
        · rcases hA.later i hc hm with h1 | h1 | ⟨h1, _⟩
          · exact .inl ((hRs i).mpr (hkeep i ((hXs i).mp h1)))
          · exact .inr (hRh i ((hYh i).mpr ⟨(hS2h i).mpr h1, .inl fun hin => hJ (by omega)⟩))
          · have := h1 t ((hXs t).mpr (.inr htp)); omega
      · have hct := hlow t hti
        have hiT : i ≤ a.justified.2 := by rw [htopId]; exact (L.hreal i (L.curMade i hc)).2
        by_cases hnl : i < a.next
        · have := listMax_ge ht i (hids i (hwin i hc hnl (by omega) hiT) hc); omega
        · exact (hRs i).mpr (hkeep i (.inl (r.afterNone rfl (hRsy hsy) i hc (by omega) hm)))
      · rw [hRs] at hi
        rcases (hS2s i).mp hi with h0 | hp
        · rcases hmark i h0 hu with h1 | h1
          · exact .inr (.inl h1)
          · exact .inl ((hRu i).mpr ((hS2u i).mpr (.inl h1)))
        · exact .inl ((hRu i).mpr ((hS2u i).mpr (.inr hp)))
      · exact (r.known t (.inl hti)).2
  · exact hR

/-- What the stale commit leaves of the store's ids: what was stored and the page, what was unverified and the page; it
drops no anchor. -/
theorem commitStale_store (h : HStore) (w : HistoryWorld) (a : PageRec) (page : List Nat) (closed : Nat × Nat)
    (hsp : a.entry.sp = Space.main) (m : Nat → List Space) :
    let Z := (w.fillToTop a page (staleStoreIn m Space.main true h page page a.ids closed a.newest)).raised
    (∀ i, i ∈ Z.stored ↔ i ∈ h.stored ∨ i ∈ page) ∧ (∀ i, i ∈ Z.unverified ↔ i ∈ h.unverified ∨ i ∈ page) ∧
      (Z.synced = none → h.synced = none) := by
  intro Z
  have e1 := staleStoreIn_main m true h page page a.ids closed a.newest
  have hXs := storePageX_stored h page closed
  refine ⟨fun i => ?_, fun i => ?_, fun hz => ?_⟩
  · simp only [Z, raised_stored, fillToTop_stored, e1.stored, staleStore, HStore.closeFill, storePage_eq]
    exact hXs i
  · simp only [Z, raised_unverified, fillToTop_unverified, e1.unverified, staleStore, HStore.closeFill, storePage_eq]
    simp [storePageX]
  · have h1 := raised_synced_none hz
    rw [(fillToTop_main w hsp page _).synced] at h1
    unfold HistoryWorld.fillToTopMain at h1
    have h2 : (staleStoreIn m Space.main true h page page a.ids closed a.newest).synced = none := by
      split at h1
      · unfold HStore.raiseTo at h1
        split at h1
        · simp at h1
        · exact h1
      · exact h1
    rw [e1.synced] at h2
    have h3 := raised_synced_none h2
    exact raised_synced_none (s := storePageX h page closed) h3

/-! ### Revalidation -/

/-- A revalidation's store (`validateStore`): what was stored but the gone and the page's new ids; what was unverified
but what the page or the confirmation vouches for and the gone; holes added only. -/
theorem validateStore_facts (h : HStore) (page G found : List Nat) :
    (∀ i, i ∈ (validateStore h page G found).stored ↔ (i ∈ h.stored ∧ i ∉ G) ∨ (i ∈ page ∧ i ∉ h.stored)) ∧
    (∀ i, i ∈ (validateStore h page G found).unverified ↔ i ∈ h.unverified ∧ i ∉ page ∧ i ∉ found ∧ i ∉ G) ∧
    (validateStore h page G found).synced = h.synced ∧
    (∀ i, (validateStore h page G found).hole i ↔ h.hole i ∨
      (h.anchor + 1 ≤ i ∧ i ≤ (listMax (page.filter fun j => !h.stored.contains j)).getD 0 - 1)) := by
  refine ⟨fun i => ?_, fun i => ?_, rfl, fun i => ?_⟩
  · simp only [validateStore, List.mem_append, List.mem_filter, Bool.not_eq_true', List.contains_eq_mem,
      decide_eq_false_iff_not]
  · simp only [validateStore, List.mem_filter, Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem,
      decide_eq_false_iff_not, and_assoc]
  · simp only [HStore.hole, validateStore]; exact inHole_append_uncovered _ _ _ i

/-- A revalidation's write (M5b): the page's ids not deleted since stored, the gone deleted, what it vouches for settled.
An id it settles that nothing above the stored pts touches is the server's or a cleared top: a page id or a found one is
the server's or heard deleted, and a stored id heard deleted is so (`hheard`). -/
theorem ChatG.validate (g : ChatG log cur mine cl P h) (L : ChatLog log cur mine)
    {heard : Nat → Prop} {n : Nat} {c : Bool} {a : PageRec} (r : RecG log cur mine cl heard P n c h sm a) (hg1 : a.gaps = 1)
    {page found : List Nat} (hpg : ∀ j, j ∈ page ↔ j ∈ a.ids ∧ ¬ (heard j ∧ j ∉ h.stored ∧ ¬ cur j))
    (hfd : ∀ j ∈ found, j ∈ a.found.getD [] ∧ j ∈ h.stored)
    (hheard : ∀ i ∈ h.stored, i ∈ h.unverified → (i ∈ a.ids ∨ i ∈ a.found.getD []) → heard i → StillAt log P i →
      cur i ∨ cl i) (m : Nat → List Space) :
    ChatG log cur mine cl P (validateStoreAll m h page (a.gone.getD []) found).raised := by
  have hpos : ∀ i, cur i → 0 < i := fun i hc => (L.hreal i (L.curMade i hc)).1
  have hG : ∀ i ∈ a.gone.getD [], ¬ cur i := by
    intro i hi
    cases hgo : a.gone with
    | none => rw [hgo] at hi; cases hi
    | some g' => rw [hgo] at hi; exact r.gone hg1 g' hgo i hi
  have hsettled : ∀ i ∈ h.stored, i ∈ h.unverified → StillAt log P i → i ∈ page ∨ i ∈ found → cur i ∨ cl i := by
    intro i hi hu hs hpf
    have hw : cur i ∨ heard i ∨ ¬ StillAt log P i := by
      rcases hpf with hp | hf
      · exact r.ids hg1 i ((hpg i).mp hp).1
      · have := (hfd i hf).1
        cases hfo : a.found with
        | none => rw [hfo] at this; cases this
        | some f => rw [hfo] at this; exact r.found hg1 f hfo i this
    rcases hw with h1 | h1 | h1
    · exact .inl h1
    · exact hheard i hi hu (hpf.imp (fun hp => ((hpg i).mp hp).1) fun hf => (hfd i hf).1) h1 hs
    · exact absurd hs h1
  have hnew : ∀ j ∈ page, j ∉ h.stored → StillAt log P j → cur j := by
    intro j hj hns hs
    obtain ⟨hid, hnd⟩ := (hpg j).mp hj
    rcases r.ids hg1 j hid with h1 | h1 | h1
    · exact h1
    · exact Classical.byContradiction fun hc => hnd ⟨h1, hns, hc⟩
    · exact absurd hs h1
  generalize a.gone.getD [] = G at hG ⊢
  obtain ⟨hVs, hVu, hVsy, hVh⟩ := validateStore_facts h page G found
  refine ChatOk.raised (ChatOk.congr ?_ (validateStoreAll_mainEq m h page G found)) fun _ hk => hk.2
  generalize hV : validateStore h page G found = V at hVs hVu hVsy hVh
  have hkeep : ∀ i, cur i → i ∈ h.stored → i ∈ V.stored := fun i hc hi => (hVs i).mpr (.inl ⟨hi, fun hg => hG i hg hc⟩)
  have hunv : ∀ i ∈ h.stored, StillAt log P i → i ∈ h.unverified → i ∉ G → i ∈ V.unverified ∨ cur i ∨ cl i := by
    intro i hi hs hu hg
    by_cases hpf : i ∈ page ∨ i ∈ found
    · exact .inr (hsettled i hi hu hs hpf)
    · exact .inl ((hVu i).mpr ⟨hu, fun h' => hpf (.inl h'), fun h' => hpf (.inr h'), hg⟩)
  refine ⟨fun i hc hm => ?_, fun i hc hm => ?_, fun i hi hu => ?_, fun a' ha i hc hl hm => ?_,
    fun a' ha i hi hl hu => ?_, fun i hi => ?_, fun a' ha => g.capped a' (hVsy ▸ ha), fun a' ha hc => ?_⟩
  · exact (g.made i hc hm).imp (hkeep i hc) fun hh => (hVh i).mpr (.inl hh)
  · rcases g.later i hc hm with h1 | h1 | ⟨h1, h2⟩
    · exact .inl (hkeep i hc h1)
    · exact .inr (.inl ((hVh i).mpr (.inl h1)))
    by_cases hx : i ∈ V.stored
    · exact .inl hx
    by_cases hfr : ∃ j ∈ page, j ∉ h.stored ∧ i < j
    · obtain ⟨j, hj, hjs, hij⟩ := hfr
      refine .inr (.inl ((hVh i).mpr (.inr ⟨?_, ?_⟩)))
      · cases hsy : h.synced with
        | none => simp only [HStore.anchor, hsy, Option.getD_none]; exact hpos i hc
        | some a0 => simp only [HStore.anchor, hsy, Option.getD_some]; exact h2 a0 hsy
      · have hjf : j ∈ page.filter fun j => !h.stored.contains j := List.mem_filter.mpr ⟨hj, by simpa using hjs⟩
        cases hM : listMax (page.filter fun j => !h.stored.contains j) with
        | none => rw [listMax_none hM] at hjf; cases hjf
        | some M => have := listMax_ge hM j hjf; simp only [Option.getD_some]; omega
    · refine .inr (.inr ⟨fun j hj => ?_, fun a0 ha => h2 a0 (hVsy ▸ ha)⟩)
      rcases (hVs j).mp hj with ⟨hj', _⟩ | ⟨hj', hjs⟩
      · exact h1 j hj'
      · have hne : j ≠ i := fun e => hx (e ▸ hj)
        have : ¬ i < j := fun hlt => hfr ⟨j, hj', hjs, hlt⟩
        omega
  · rcases (hVs i).mp hi with ⟨h0, hg⟩ | ⟨hp, hns⟩
    · rcases g.ghost i h0 hu with h1 | h1 | h1 | h1
      · exact (hunv i h0 hu h1 hg).elim .inl fun h2 => .inr (h2.imp id .inl)
      · exact .inr (.inl h1)
      · exact .inr (.inr (.inl h1))
      · exact .inr (.inr (.inr ((hVh i).mpr (.inl h1))))
    · exact .inr (.inl (hnew i hp hns hu))
  · rw [hVsy] at ha; exact hkeep i hc (g.anchored a' ha i hc hl hm)
  · rw [hVsy] at ha
    rcases (hVs i).mp hi with ⟨h0, hg⟩ | ⟨hp, hns⟩
    · rcases g.above a' ha i h0 hl hu with h1 | h1 | h1
      · exact hunv i h0 hu h1 hg
      · exact .inr (.inl h1)
      · exact .inr (.inr h1)
    · exact .inr (.inl (hnew i hp hns hu))
  · rcases (hVs i).mp hi with ⟨h0, _⟩ | ⟨hp, _⟩
    · exact g.known i h0
    · exact r.known i (.inl ((hpg i).mp hp).1)
  · rw [hVsy] at ha; exact hkeep a' hc (g.top a' ha hc)


/-! ### A fill of another space (a thread's, a tag's): in the one world its page is empty, so its commit only deletes
what its confirmation found gone -/

theorem fillToTop_other (w : HistoryWorld) {a : PageRec} (hsp : a.entry.sp ≠ Space.main) (page : List Nat) (s : HStore) :
    w.fillToTop a page s = s := by
  unfold HistoryWorld.fillToTop
  have : (a.entry.sp == Space.main) = false := by simpa using hsp
  simp [this]

theorem ChatG.storeOtherEmpty (g : ChatG log cur mine cl P h) (m : Nat → List Space) {sp : Space} (hsp : sp ≠ Space.main)
    (closed : Nat × Nat) : ChatG log cur mine cl P (h.storePageIn m sp [] closed) := by
  obtain ⟨L, hY⟩ := storePageIn_other_eq h m hsp [] closed
  rw [hY]
  refine ChatG.raised (ChatOk.wider g ?_ ?_ ?_ fun i hi => ?_)
  · rw [withHolesIn_stored, fillOthers_stored]; simp
  · rw [withHolesIn_unverified, fillOthers_unverified]
  · rw [withHolesIn_synced, fillOthers_synced]
  · refine ((withHolesIn_mainEq _ hsp L).hole i).mpr (fillOthers_hole _ m sp _ _ closed i (.inl ?_))
    simpa [HStore.hole] using hi

theorem ChatG.commitOther (g : ChatG log cur mine cl P h) {a : PageRec} (hsp : a.entry.sp ≠ Space.main)
    {G : List Nat} (hG : ∀ i ∈ G, ¬ cur i) (w : HistoryWorld) (ch : Bool) (closed : Nat × Nat)
    (m : Nat → List Space) :
    ChatG log cur mine cl P (w.fillToTop a [] ((commitStoreIn m a.entry.sp ch h [] G a.ids closed
      a.newest).reholeAfter a.entry.sp ch a.justified closed [])).raised := by
  rw [fillToTop_other w hsp]
  refine ChatG.raised (ChatOk.congr ?_ ((reholeAfter_mainEq_of_ne _ hsp _ _ _ _).trans
    (commitStoreIn_other m hsp ch h [] G a.ids closed a.newest)))
  have hX := g.storeOtherEmpty m hsp closed
  exact ChatOk.drop hX hG (fun _ hx => .inl hx) (fun i => by simp [HStore.dropGone, List.mem_filter])
    (fun i => by simp [HStore.dropGone, List.mem_filter]) rfl rfl

theorem ChatG.staleOther (g : ChatG log cur mine cl P h) {a : PageRec} (hsp : a.entry.sp ≠ Space.main)
    (w : HistoryWorld) (ch : Bool) (closed : Nat × Nat) (m : Nat → List Space) :
    ChatG log cur mine cl P (w.fillToTop a [] (staleStoreIn m a.entry.sp ch h [] [] a.ids closed a.newest)).raised := by
  rw [fillToTop_other w hsp]
  refine ChatG.raised (ChatOk.congr ?_ (staleStoreIn_other m hsp ch h [] [] a.ids closed a.newest))
  have hX := g.storeOtherEmpty m hsp closed
  exact ChatOk.moreUnverified hX rfl rfl rfl (fun i hi => by simp [HStore.addUnverified, hi])

/-! ### A fill of another space with its page (phase C4k): in the main history its new ids are stored, each with R2's
hole below it from just above the anchor -/

theorem raised_addUnverified (s : HStore) (U : List Nat) : (s.addUnverified U).raised = s.raised.addUnverified U := by
  unfold HStore.raised HStore.addUnverified
  dsimp only
  split
  · split <;> rfl
  · rfl

theorem withHolesIn_addUnverified (s : HStore) {sp : Space} (h : sp ≠ Space.main) (L : List (Nat × Nat)) (U : List Nat) :
    (s.addUnverified U).withHolesIn sp L = (s.withHolesIn sp L).addUnverified U := by
  unfold HStore.withHolesIn HStore.addUnverified; rw [if_neg h, if_neg h]

/-- Another space's fill's page stored, `U` marked unverified: each new id the server's when untouched, or in `U`. -/
theorem ChatOk.storeOther (ok : ChatOk cur mk un cl kn cap s) {m : Nat → List Space} (hmain : ∀ i, Space.main ∈ m i)
    {sp : Space} (hsp : sp ≠ Space.main) {page : List Nat} (closed : Nat × Nat) (hpos : ∀ i, cur i → 0 < i) {U : List Nat}
    (hpage : ∀ j ∈ page, j ∉ s.stored → (un j → cur j ∨ j ∈ U) ∧ kn j) (hk : ∀ i, kn i → cap i) :
    ChatOk cur mk un cl kn cap ((s.storePageIn m sp page closed).addUnverified U) := by
  obtain ⟨L, hY⟩ := storePageIn_other_eq s m hsp page closed
  rw [hY, ← raised_addUnverified, ← withHolesIn_addUnverified _ hsp]
  refine ChatOk.raised (ChatOk.congr ?_ (withHolesIn_mainEq _ hsp L)) hk
  generalize hF : page.filter (fun i => !s.stored.contains i) = F
  have hFm : ∀ j, j ∈ F ↔ j ∈ page ∧ j ∉ s.stored := by
    intro j; rw [← hF]; simp [List.mem_filter]
  generalize hT : (({ s with stored := s.stored ++ F } : HStore).fillOthers m sp F s.anchor closed).addUnverified U = T
  have hTs : ∀ i, i ∈ T.stored ↔ i ∈ s.stored ∨ i ∈ F := by
    intro i; rw [← hT, HStore.addUnverified, fillOthers_stored]; simp
  have hTu : T.unverified = s.unverified ++ U := by rw [← hT, HStore.addUnverified, fillOthers_unverified]
  have hTy : T.synced = s.synced := by rw [← hT, HStore.addUnverified, fillOthers_synced]
  have hTh : ∀ i, s.hole i → T.hole i := by
    intro i hi; rw [← hT]
    exact fillOthers_hole _ m sp F _ closed i (.inl (by simpa [HStore.hole] using hi))
  have hR2 : ∀ M ∈ F, ∀ i, s.anchor + 1 ≤ i → i ≤ M - 1 → T.hole i := by
    intro M hM i h1 h2; rw [← hT]
    exact fillOthers_hole _ m sp F _ closed i (.inr ⟨hsp, M, hM, hmain M, h1, h2⟩)
  have hfresh : ∀ j ∈ F, (un j → cur j ∨ j ∈ U) ∧ kn j := fun j hj => hpage j ((hFm j).mp hj).1 ((hFm j).mp hj).2
  have hU : ∀ j, j ∈ s.unverified → j ∈ T.unverified := fun j hj => by rw [hTu]; exact List.mem_append_left _ hj
  have hU' : ∀ j, j ∈ U → j ∈ T.unverified := fun j hj => by rw [hTu]; exact List.mem_append_right _ hj
  refine ⟨fun i hc hm => ?_, fun i hc hm => ?_, fun i hi hu => ?_, fun a ha i hc hl hm => ?_, fun a ha i hi hl hu => ?_,
    fun i hi => ?_, ?_, fun a ha hc => ?_⟩
  · exact (ok.made i hc hm).imp (fun h => (hTs i).mpr (.inl h)) (hTh i)
  · rcases ok.later i hc hm with h | h | ⟨hall, hsy⟩
    · exact .inl ((hTs i).mpr (.inl h))
    · exact .inr (.inl (hTh i h))
    · by_cases hex : ∃ M ∈ F, i ≤ M
      · obtain ⟨M, hM, hle⟩ := hex
        rcases Nat.lt_or_eq_of_le hle with hlt | rfl
        · refine .inr (.inl (hR2 M hM i ?_ (by omega)))
          unfold HStore.anchor
          cases hs : s.synced with
          | none => have := hpos i hc; simp; omega
          | some a => have := hsy a hs; simp; omega
        · exact .inl ((hTs i).mpr (.inr hM))
      · refine .inr (.inr ⟨fun j hj => ?_, by rw [hTy]; exact hsy⟩)
        rcases (hTs j).mp hj with h | h
        · exact hall j h
        · exact Nat.lt_of_not_le fun h' => hex ⟨j, h, h'⟩
  · rcases (hTs i).mp hi with h | h
    · exact (ok.ghost i h hu).imp (hU i) (Or.imp id (Or.imp id (hTh i)))
    · rcases (hfresh i h).1 hu with h1 | h1
      · exact .inr (.inl h1)
      · exact .inl (hU' i h1)
  · rw [hTy] at ha; exact (hTs i).mpr (.inl (ok.anchored a ha i hc hl hm))
  · rw [hTy] at ha
    rcases (hTs i).mp hi with h | h
    · exact (ok.above a ha i h hl hu).imp (hU i) id
    · rcases (hfresh i h).1 hu with h1 | h1
      · exact .inr (.inl h1)
      · exact .inl (hU' i h1)
  · rcases (hTs i).mp hi with h | h
    · exact ok.known i h
    · exact (hfresh i h).2
  · rw [hTy]; exact ok.capped
  · rw [hTy] at ha; exact (hTs a).mpr (.inl (ok.top a ha hc))

theorem addUnverified_nil_mainEq (s : HStore) : MainEq (s.addUnverified []) s :=
  ⟨rfl, rfl, by simp [HStore.addUnverified], rfl, rfl⟩

/-- What the commit of another space's fill stores, as its main history sees it. -/
theorem commitOther_store (h : HStore) (w : HistoryWorld) {a : PageRec} (hsp : a.entry.sp ≠ Space.main) (page G : List Nat)
    (closed : Nat × Nat) (ch : Bool) (m : Nat → List Space) :
    let Z := (w.fillToTop a page ((commitStoreIn m a.entry.sp ch h page G a.ids closed a.newest).reholeAfter a.entry.sp
      ch a.justified closed [])).raised
    (∀ i, i ∈ Z.stored ↔ (i ∈ h.stored ∨ i ∈ page) ∧ i ∉ G) ∧ (∀ i, i ∈ Z.unverified ↔ i ∈ h.unverified ∧ i ∉ G) ∧
      (Z.synced = none → h.synced = none) := by
  intro Z
  have E := (reholeAfter_mainEq_of_ne (commitStoreIn m a.entry.sp ch h page G a.ids closed a.newest) hsp ch a.justified
    closed []).trans (commitStoreIn_other m hsp ch h page G a.ids closed a.newest)
  have hZ : Z = ((commitStoreIn m a.entry.sp ch h page G a.ids closed a.newest).reholeAfter a.entry.sp
      ch a.justified closed []).raised := by simp only [Z, fillToTop_other w hsp]
  obtain ⟨L, hY⟩ := storePageIn_other_eq h m hsp page closed
  refine ⟨fun i => ?_, fun i => ?_, fun hz => ?_⟩
  · rw [hZ, raised_stored, E.stored, hY]
    by_cases h0 : i ∈ h.stored <;> simp [HStore.dropGone, List.mem_filter, fillOthers_stored, h0]
  · rw [hZ, raised_unverified, E.unverified, hY]
    simp [HStore.dropGone, List.mem_filter, fillOthers_unverified]
  · rw [hZ] at hz
    have h1 := raised_synced_none hz
    rw [E.synced, hY] at h1
    simp only [HStore.dropGone] at h1
    have h2 := raised_synced_none h1
    rw [withHolesIn_synced, fillOthers_synced] at h2
    exact h2

/-- The commit of another space's fill keeps G of the main history: its page stored as `storeOther`, the gone deleted. -/
theorem ChatG.commitOtherPage (g : ChatG log cur mine cl P h) (L : ChatLog log cur mine) {a : PageRec}
    (hsp : a.entry.sp ≠ Space.main) {m : Nat → List Space} (hmain : ∀ i, Space.main ∈ m i) {page G : List Nat}
    (hpage : ∀ j ∈ page, j ∉ h.stored → (StillAt log P j → cur j) ∧ (mine j ∧ Made log j))
    (hG : ∀ i ∈ G, ¬ cur i) (w : HistoryWorld) (ch : Bool) (closed : Nat × Nat) :
    ChatG log cur mine cl P (w.fillToTop a page ((commitStoreIn m a.entry.sp ch h page G a.ids closed
      a.newest).reholeAfter a.entry.sp ch a.justified closed [])).raised := by
  rw [fillToTop_other w hsp]
  refine ChatG.raised (ChatOk.congr ?_ ((reholeAfter_mainEq_of_ne _ hsp _ _ _ _).trans
    (commitStoreIn_other m hsp ch h page G a.ids closed a.newest)))
  have hX := ChatOk.congr (ChatOk.storeOther g hmain hsp closed (fun i hc => (L.hreal i (L.curMade i hc)).1) (U := [])
    (fun j hj h0 => ⟨fun hs => .inl ((hpage j hj h0).1 hs), (hpage j hj h0).2⟩) fun _ hk => hk.2)
    (addUnverified_nil_mainEq _).symm
  exact ChatOk.drop hX hG (fun _ hx => .inl hx) (fun i => by simp [HStore.dropGone, List.mem_filter])
    (fun i => by simp [HStore.dropGone, List.mem_filter]) rfl rfl

/-- A channel's stale commit of another space's fill: its page stored and unverified. -/
theorem ChatG.staleOtherPage (g : ChatG log cur mine cl P h) (L : ChatLog log cur mine) {a : PageRec}
    (hsp : a.entry.sp ≠ Space.main) {m : Nat → List Space} (hmain : ∀ i, Space.main ∈ m i) {page : List Nat}
    (hpage : ∀ j ∈ page, j ∉ h.stored → mine j ∧ Made log j)
    (w : HistoryWorld) (ch : Bool) (closed : Nat × Nat) :
    ChatG log cur mine cl P (w.fillToTop a page (staleStoreIn m a.entry.sp ch h page page a.ids closed a.newest)).raised := by
  rw [fillToTop_other w hsp]
  refine ChatG.raised (ChatOk.congr ?_ (staleStoreIn_other m hsp ch h page page a.ids closed a.newest))
  exact ChatOk.storeOther g hmain hsp closed (fun i hc => (L.hreal i (L.curMade i hc)).1)
    (fun j hj h0 => ⟨fun _ => .inr hj, hpage j hj h0⟩) fun _ hk => hk.2

/-- What a stale commit of another space's fill stores, as its main history sees it. -/
theorem staleOther_store (h : HStore) (w : HistoryWorld) {a : PageRec} (hsp : a.entry.sp ≠ Space.main) (page : List Nat)
    (closed : Nat × Nat) (ch : Bool) (m : Nat → List Space) :
    let Z := (w.fillToTop a page (staleStoreIn m a.entry.sp ch h page page a.ids closed a.newest)).raised
    (∀ i, i ∈ Z.stored ↔ i ∈ h.stored ∨ i ∈ page) ∧ (∀ i, i ∈ Z.unverified ↔ i ∈ h.unverified ∨ i ∈ page) ∧
      (Z.synced = none → h.synced = none) := by
  intro Z
  have E := staleStoreIn_other m hsp ch h page page a.ids closed a.newest
  have hZ : Z = (staleStoreIn m a.entry.sp ch h page page a.ids closed a.newest).raised := by
    simp only [Z, fillToTop_other w hsp]
  obtain ⟨L, hY⟩ := storePageIn_other_eq h m hsp page closed
  refine ⟨fun i => ?_, fun i => ?_, fun hz => ?_⟩
  · rw [hZ, raised_stored, E.stored, hY]
    by_cases h0 : i ∈ h.stored <;> simp [HStore.addUnverified, List.mem_filter, fillOthers_stored, h0]
  · rw [hZ, raised_unverified, E.unverified, hY]
    simp [HStore.addUnverified, fillOthers_unverified]
  · rw [hZ] at hz
    have h1 := raised_synced_none hz
    rw [E.synced, hY] at h1
    simp only [HStore.addUnverified] at h1
    have h2 := raised_synced_none h1
    rw [withHolesIn_synced, fillOthers_synced] at h2
    exact h2

end Proofs
