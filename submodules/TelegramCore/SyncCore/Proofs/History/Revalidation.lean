import Proofs.History.Liveness

/-!
Revalidation's liveness (M5b Task 4): from every reachable world whose core runs, quiescent steps reach one where every
viewed space has no hole and no chat viewed in its main history has anything to revalidate
(`history_revalidated_reachable`; the model's revalidation is a main-history batch, fed for a main view). The measure is lexicographic:
Liveness's `mu` first (stale pages, owed chats, unstored server ids, the viewed anchors' gap, the viewed spaces' held
ids), then `vV`, the main-viewed chats' ids to validate (`HStore.toValidate`). No quiescent step raises the pair: a step that can add an id to
validate (a stale page's commit, which tags its page; a close, which uncovers tagged ids; an owed delivery) lowers
`mu`. A drain settles; from a settled world without holes a viewed chat's revalidation fill takes its highest id out of
`toValidate`, so `vV` drops.
-/

namespace Model

open SyncCore SyncCore.History

/-! ### Two facts of every reachable world: an unverified id is stored, and a space is viewed once -/

def UnvOk (w : HistoryWorld) : Prop := ∀ p, ∀ i ∈ (w.store p).unverified, i ∈ (w.store p).stored

theorem UnvOk.congr {w w' : HistoryWorld} (h : UnvOk w) (hs : w'.stores = w.stores) : UnvOk w' := by
  intro p i hi
  have : w'.store p = w.store p := by simp [HistoryWorld.store, hs]
  rw [this] at hi ⊢; exact h p i hi

/-- Safety's `AnchorOk.unverified`. -/
theorem unvOk_always {w : HistoryWorld} (h : HReachable w) : UnvOk w := (hInvAll_always h).2.2.unverified

/-- A chat's space is viewed once. -/
theorem viewing_nodup {w : HistoryWorld} (h : HReachable w) : w.viewing.Nodup := by
  induction h with
  | initial => exact List.nodup_nil
  | @step w c w' hr hs ih =>
    cases c with
    | viewOn peer sp =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs
      · rename_i hc
        cases hs
        simp only [Bool.or_eq_true, not_or] at hc
        exact List.nodup_cons.mpr ⟨by simpa using hc.1.1, ih⟩
    | viewOff peer sp =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih.filter _
      · cases hs
    | fail i =>
      simp only [HistoryWorld.next, Option.map_eq_some_iff] at hs
      obtain ⟨_, _, rfl⟩ := hs; exact ih
    | confirmFail i =>
      simp only [HistoryWorld.next, Option.map_eq_some_iff] at hs
      obtain ⟨_, _, rfl⟩ := hs; exact ih
    | newMessage peer =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · split at hs
        · cases hs; exact ih
        · cases hs; exact ih
      · cases hs
    | newMessages peer more =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · split at hs
        · cases hs; exact ih
        · cases hs; exact ih
      · cases hs
    | delete peer id =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | gap peer lo hi' drop =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | missed peer =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | foreignWrite peer id =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | tooLong peer drop =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs; exact ih
    | resetPastNoTop peer =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | resetPast peer top =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | channelReset peer how =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hs
      obtain ⟨c, _, hs⟩ := hs
      split at hs
      · cases hs; exact ih
      · cases hs
    | dialogTop peer =>
      simp only [HistoryWorld.next, Option.bind_eq_some_iff, Option.map_eq_some_iff] at hs
      obtain ⟨c, _, top, _, rfl⟩ := hs
      exact ih
    | link peer sp id =>
      simp only [HistoryWorld.next] at hs
      split at hs
      · split at hs
        · cases hs
        · cases hs; rw [(feed_stores w _).2]; exact ih
      · cases hs
    | _ => rw [(quiescent_mu (holesOk_always hr) (hInvAll_always hr).1 (hInvAll_always hr).2.2 rfl hs).2]; exact ih
  | kill _ ih => exact ih
  | launch _ _ ih => exact ih

/-! ### The ids to validate -/

def uCount (s : HStore) : Nat := s.toValidate.length

/-- The chats viewed in their main history: the model's revalidation (`validate`), a main-history batch, is fed for
them. -/
def mainViews (w : HistoryWorld) : List Nat := (w.viewing.filter (·.2 == Space.main)).map (·.1)

theorem mem_mainViews {w : HistoryWorld} {p : Nat} : p ∈ mainViews w ↔ (p, Space.main) ∈ w.viewing := by
  unfold mainViews
  simp only [List.mem_map, List.mem_filter, beq_iff_eq]
  constructor
  · rintro ⟨⟨q, sp⟩, ⟨hm, hsp⟩, rfl⟩
    simp only at hsp; subst hsp; exact hm
  · intro h; exact ⟨(p, Space.main), ⟨h, rfl⟩, rfl⟩

theorem mainViews_nodup {w : HistoryWorld} (h : w.viewing.Nodup) : (mainViews w).Nodup := by
  unfold mainViews
  have hf := h.filter (·.2 == Space.main)
  unfold List.Nodup at hf ⊢
  rw [List.pairwise_map]
  refine hf.imp_of_mem fun {a b} ha hb hab heq => hab ?_
  have ha2 := (List.mem_filter.mp ha).2
  have hb2 := (List.mem_filter.mp hb).2
  simp only [beq_iff_eq] at ha2 hb2
  exact Prod.ext heq (ha2.trans hb2.symm)

theorem mainViews_congr {w w' : HistoryWorld} (hv : w'.viewing = w.viewing) : mainViews w' = mainViews w := by
  unfold mainViews; rw [hv]

/-- The main-viewed chats' ids to validate. -/
def uV (w : HistoryWorld) : Nat := ((mainViews w).map fun p => uCount (w.store p)).sum

def vV (w : HistoryWorld) : Nat := uV w

theorem filter_mono_sublist {p q : Nat → Bool} : ∀ (l : List Nat), (∀ x ∈ l, p x = true → q x = true) →
    (l.filter p).Sublist (l.filter q)
  | [], _ => List.Sublist.slnil
  | x :: rest, h => by
    have ih := filter_mono_sublist rest (fun y hy => h y (List.mem_cons_of_mem _ hy))
    simp only [List.filter_cons]
    by_cases hp : p x = true
    · simp only [hp, ite_true, h x List.mem_cons_self hp]; exact ih.cons_cons x
    · simp only [hp, Bool.false_eq_true, ite_false]
      split
      · exact ih.cons x
      · exact ih

theorem sublist_length_lt {l m : List Nat} (h : l.Sublist m) {x : Nat} (hx : x ∈ m) (hn : x ∉ l) :
    l.length < m.length := by
  rcases Nat.lt_or_eq_of_le h.length_le with h' | h'
  · exact h'
  · exact absurd ((h.eq_of_length h') ▸ hx) hn

/-- A commit that stores its page and deletes some stored ids, drops tags and opens no hole leaves no more to validate,
and less when an id to validate loses its tag. -/
theorem toValidate_sublist {s s' : HStore} (hu : ∀ i ∈ s.unverified, i ∈ s.stored) {page gone : List Nat}
    (hst : s'.stored = (s.stored.filter fun i => !gone.contains i) ++ page.filter fun i => !s.stored.contains i)
    (hunv : ∀ i ∈ s'.unverified, i ∈ s.unverified) (hh : ∀ i, s.inHole i = true → s'.inHole i = true) :
    s'.toValidate.Sublist s.toValidate := by
  unfold HStore.toValidate
  rw [hst, List.filter_append]
  have hB : (page.filter fun i => !s.stored.contains i).filter
      (fun i => s'.unverified.contains i && !s'.inHole i && decide (0 < i) && decide (i ≤ topId)) = [] := by
    rw [List.filter_eq_nil_iff]
    intro i hi
    have hns : i ∉ s.stored := by simpa using (List.mem_filter.mp hi).2
    have : i ∉ s'.unverified := fun h => hns (hu i (hunv i h))
    simp [this]
  rw [hB, List.append_nil]
  refine (List.Sublist.filter _ List.filter_sublist).trans (filter_mono_sublist _ fun i _ h => ?_)
  simp only [Bool.and_eq_true, List.contains_iff_mem, Bool.not_eq_true', decide_eq_true_eq] at h ⊢
  refine ⟨⟨⟨hunv i h.1.1.1, ?_⟩, h.1.2⟩, h.2⟩
  cases hs : s.inHole i with
  | false => rfl
  | true => exact absurd (hh i hs) (by simp [h.1.1.2])

theorem toValidate_raised (s : HStore) : s.raised.toValidate = s.toValidate := by
  simp only [HStore.toValidate, HStore.inHole, raised_stored, raised_holes, raised_unverified]

theorem toValidate_mainEq {s t : HStore} (h : MainEq s t) : s.toValidate = t.toValidate := by
  unfold HStore.toValidate HStore.inHole; rw [h.stored, h.unverified, h.holes]

theorem uCount_mainEq {s t : HStore} (h : MainEq s t) : uCount s = uCount t := by
  unfold uCount; rw [toValidate_mainEq h]

/-- A fresh commit tags nothing: its store's unverified ids are the store's before, but the gone. -/
theorem commitStoreIn_unverified (m : Nat → List Space) (sp : Space) (ch : Bool) (s : HStore)
    (page gone answer : List Nat) (closed : Nat × Nat) (n₀ : Nat) :
    ∀ i ∈ (commitStoreIn m sp ch s page gone answer closed n₀).unverified, i ∈ s.unverified := by
  intro i hi
  by_cases hsp : sp = Space.main
  · rw [(commitStoreIn_main' m hsp ch s page gone answer closed n₀).unverified] at hi
    simp only [commitStore, HStore.closeFill, HStore.storePage, raised_unverified, List.mem_filter] at hi
    exact hi.1
  · rw [(commitStoreIn_other m hsp ch s page gone answer closed n₀).unverified] at hi
    simp only [HStore.dropGone, List.mem_filter] at hi
    rw [← (storePageIn_other s m hsp page closed).2.1]
    exact hi.1

theorem uCount_raised (s : HStore) : uCount s.raised = uCount s := by
  unfold uCount; rw [toValidate_raised]

theorem uCount_validate {s : HStore} (hu : ∀ i ∈ s.unverified, i ∈ s.stored) (page gone found : List Nat) :
    uCount (validateStore s page gone found) ≤ uCount s :=
  (toValidate_sublist hu rfl (fun _ hi => (List.mem_filter.mp hi).1) (fun i hs => by
    simp only [HStore.inHole, validateStore, List.any_append, Bool.or_eq_true] at hs ⊢; exact Or.inl hs)).length_le

/-- A store whose stored ids are distinct, whose tags were all tags before and whose holes cover at least what they did
has no more to validate. -/
theorem uCount_sub {s s' : HStore} (hu : ∀ i ∈ s.unverified, i ∈ s.stored) (hnd : s'.stored.Nodup)
    (hunv : ∀ i ∈ s'.unverified, i ∈ s.unverified) (hh : ∀ i, s.inHole i = true → s'.inHole i = true) :
    uCount s' ≤ uCount s := by
  unfold uCount
  refine List.Nodup.length_le_of_subset (hnd.sublist List.filter_sublist) fun i hi => ?_
  simp only [HStore.toValidate, List.mem_filter, Bool.and_eq_true, List.contains_iff_mem, Bool.not_eq_true',
    decide_eq_true_eq] at hi ⊢
  obtain ⟨_, ⟨⟨h1, h2⟩, h3⟩, h4⟩ := hi
  refine ⟨hu i (hunv i h1), ⟨⟨hunv i h1, ?_⟩, h3⟩, h4⟩
  cases hs : s.inHole i with
  | false => rfl
  | true => exact absurd (hh i hs) (by simp [h2])

theorem sum_update {f g : Nat → Nat} {p : Nat} (h : ∀ q, q ≠ p → f q = g q) : ∀ (l : List Nat), l.Nodup → p ∈ l →
    (l.map f).sum + g p = (l.map g).sum + f p
  | [], _, hp => by simp at hp
  | x :: rest, hn, hp => by
    simp only [List.map_cons, List.sum_cons]
    obtain ⟨hx, hn'⟩ := List.nodup_cons.mp hn
    by_cases hxp : x = p
    · subst hxp
      have : (rest.map f).sum = (rest.map g).sum :=
        congrArg List.sum (List.map_congr_left fun q hq => h q fun h' => hx (h' ▸ hq))
      omega
    · have := sum_update h rest hn' (by rcases List.mem_cons.mp hp with h' | h'; exact absurd h'.symm hxp; exact h')
      rw [h x hxp]; omega

/-- A step that changes only `p`'s store, with the views kept, leaves no more to validate when `p`'s store has no more. -/
theorem vV_step {w w' : HistoryWorld} (hn : w.viewing.Nodup) {p : Nat} (hview : w'.viewing = w.viewing)
    (hother : ∀ q, q ≠ p → w'.store q = w.store q)
    (hcount : p ∈ mainViews w → uCount (w'.store p) ≤ uCount (w.store p)) : vV w' ≤ vV w := by
  by_cases hp : p ∈ mainViews w
  · have hc := hcount hp
    have hs := sum_update (f := fun q => uCount (w'.store q)) (g := fun q => uCount (w.store q)) (p := p)
      (fun q hq => by simp only [hother q hq]) (mainViews w) (mainViews_nodup hn) hp
    unfold vV uV; rw [mainViews_congr hview]
    omega
  · have : uV w' = uV w := by
      unfold uV; rw [mainViews_congr hview]
      exact congrArg List.sum (List.map_congr_left fun q hq => by rw [hother q fun h => hp (h ▸ hq)])
    unfold vV; omega

theorem vV_congr {w w' : HistoryWorld} (hs : w'.stores = w.stores) (hv : w'.viewing = w.viewing) : vV w' ≤ vV w := by
  have : uV w' = uV w := by unfold uV; rw [mainViews_congr hv]; simp [HistoryWorld.store, hs]
  unfold vV; omega

theorem find_of_record {w : HistoryWorld} {t : Token} {r : PageRec} (h : w.record? t = some r) :
    w.answered.find? (·.token == r.token) = some r := by
  have := (record?_mem h).2
  rw [this]; exact h

/-- A fresh commit lowers the measure, or leaves no more to validate: it tags nothing, so an id it adds to validate was
tagged under a main hole its close took; when a main view shows the chat, that close drops the measure (a new id stored,
the viewed chat's anchor raised, or else a held id leaves the viewed main history while no space holds a new one). -/
theorem fresh_vV {w W : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) (hu : UnvOk w)
    (hn : w.viewing.Nodup) {r : PageRec} (hrm : r ∈ w.answered) (hgap : r.gaps = w.gaps) {closed : Nat × Nat}
    (hchats : W.chats = w.chats) (hv : W.viewing = w.viewing) (hreq : W.requests = w.requests)
    (hgaps : W.gaps = w.gaps) (hnx : W.nextId = w.nextId)
    (hans : W.answered = w.answered.filter (·.token != r.token))
    (hstores : W.stores = (w.writeStore r.entry.key.peer (w.fillToTop r
      (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i))
      (commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
        (r.ids.filter fun i => !w.deleted.contains (r.entry.key.peer, i)) (r.gone.getD []) r.ids closed
        r.newest))).stores)
    (hnd : (W.store r.entry.key.peer).stored.Nodup) :
    MLt (mu W) (mu w) ∨ vV W ≤ vV w := by
  have okR := hi.records r hrm hgap
  generalize hpage : r.ids.filter (fun i => !w.deleted.contains (r.entry.key.peer, i)) = page at hstores
  generalize hX4 : commitStoreIn w.spacesOf r.entry.sp (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer)
    page (r.gone.getD []) r.ids closed r.newest = X4 at hstores
  have hst : ∀ q, W.store q = if q = r.entry.key.peer then (w.fillToTop r page X4).raised else w.store q := fun q => by
    have hs' : W.stores = (w.setStore r.entry.key.peer (w.fillToTop r page X4).raised).stores := hstores
    have : W.store q = (w.setStore r.entry.key.peer (w.fillToTop r page X4).raised).store q := by
      simp only [HistoryWorld.store, hs']
    rw [this, store_setStore]
  have hother : ∀ q, q ≠ r.entry.key.peer → W.store q = w.store q := fun q hq => by rw [hst]; simp [hq]
  by_cases hpv : r.entry.key.peer ∉ mainViews w
  · exact Or.inr (vV_step hn hv hother fun hp' => absurd hp' hpv)
  replace hpv : r.entry.key.peer ∈ mainViews w := Classical.not_not.mp hpv
  have hXu : ∀ i ∈ ((w.fillToTop r page X4).raised).unverified, i ∈ (w.store r.entry.key.peer).unverified :=
    fun i hi' => by
      rw [raised_unverified, fillToTop_unverified, ← hX4] at hi'
      exact commitStoreIn_unverified _ _ _ _ _ _ _ _ _ i hi'
  by_cases hcl : ∀ i, (w.store r.entry.key.peer).hole i → ((w.fillToTop r page X4).raised).hole i
  · refine Or.inr (vV_step hn hv hother fun _ => ?_)
    rw [hst]; simp only [ite_true]
    have hndX : ((w.fillToTop r page X4).raised).stored.Nodup := by
      have := hnd; rw [hst] at this; simpa using this
    exact uCount_sub (hu _) hndX hXu fun i hs' => (inHole_iff _ i).mpr (hcl i ((inHole_iff _ i).mp hs'))
  obtain ⟨i, hsi, hxi⟩ : ∃ i, (w.store r.entry.key.peer).hole i ∧ ¬ ((w.fillToTop r page X4).raised).hole i :=
    Classical.byContradiction fun hne => hcl fun i hs' => Classical.byContradiction fun hx => hne ⟨i, hs', hx⟩
  left
  have hpageS : ∀ j ∈ page, j ∈ w.serverIds r.entry.key.peer := fun j hj => by
    rw [← hpage] at hj
    obtain ⟨h1, h2⟩ := List.mem_filter.mp hj
    rcases okR.ids j h1 with h' | h'
    · exact h'
    · simp [h'] at h2
  have hgone : ∀ i ∈ w.serverIds r.entry.key.peer, i ∉ r.gone.getD [] := fun i hs hg' => by
    cases hg : r.gone with
    | none => rw [hg] at hg'; cases hg'
    | some g => rw [hg] at hg'; exact (okR.gone g hg i hg').1 hs
  have hpsub : ∀ j ∈ page, j ∈ r.ids := fun j hj => by rw [← hpage] at hj; exact (List.mem_filter.mp hj).1
  have hXs : ∀ j, j ∈ ((w.fillToTop r page X4).raised).stored ↔
      (j ∈ (w.store r.entry.key.peer).stored ∨ j ∈ page) ∧ j ∉ r.gone.getD [] := by
    by_cases hspm : r.entry.sp = Space.main
    · have hsh := commitMain_shape w.spacesOf (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
        (r.gone.getD []) r.ids closed r.newest
      rw [hspm] at hX4
      rw [hX4] at hsh
      exact (commitMain_post hsh (fillToTop_cases w r page X4)).1
    · have hsh := commitOther_shape w.spacesOf hspm (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
        (r.gone.getD []) r.ids closed r.newest
      rw [hX4] at hsh
      rw [fillToTop_other w hspm]
      exact (commitOther_post hsh).1
  have hkeep : ∀ c ∈ w.chats, c.peer = r.entry.key.peer → ∀ i ∈ c.server,
      i ∈ (w.store r.entry.key.peer).stored → i ∈ ((w.fillToTop r page X4).raised).stored := fun c hcm hcp i hi' hsi =>
    (hXs i).mpr ⟨Or.inl hsi, hgone i (by rw [← hcp, serverIds_of_mem hi.nodup hcm]; exact hi')⟩
  have hbeh : ((w.fillToTop r page X4).raised).behind = (w.store r.entry.key.peer).behind := by
    rw [raised_behind]
    rcases fillToTop_cases w r page X4 with he | ⟨n, _, he⟩
    · rw [he, ← hX4, commitStoreIn_behind]
    · rw [he]
      obtain ⟨a, ha⟩ := raiseTo_eq (X4.copyMainHoles (X4.anchor + 1) n) page
      rw [ha]; show (X4.copyMainHoles _ _).behind = _
      rw [(copyMainHoles_mainEq _ _ _).behind, ← hX4, commitStoreIn_behind]
  have h4 : (w.store r.entry.key.peer).anchor ≤ X4.anchor := by
    rw [← hX4]; exact commitStoreIn_anchor_ge _ _ _ _ _ _ _ _ _
  have hX4a : X4.anchor ≤ ((w.fillToTop r page X4).raised).anchor :=
    Nat.le_trans (fillToTop_anchor_ge _ _ _ _) (anchor_le_raised _)
  have hans' : staleRecN w.gaps W.answered ≤ staleRecN w.gaps w.answered := by
    rw [hans]; exact staleRecN_filter_le _ _ _
  refine commit_write_lt hst hchats hv hreq hgaps hnx hans' hbeh hkeep (by omega) ?_
  by_cases hnew : ∃ j ∈ page, j ∉ (w.store r.entry.key.peer).stored
  · obtain ⟨j, hj, hjn⟩ := hnew
    obtain ⟨c, hcm, hcp, hjc⟩ := chat_of_serverIds (hpageS j hj)
    exact Or.inl ⟨c, hcm, hcp, j, hjc, hjn, (hXs j).mpr ⟨Or.inr hj, hgone j (hpageS j hj)⟩⟩
  have hfresh : ∀ j ∈ page, j ∈ (w.store r.entry.key.peer).stored := fun j hj =>
    Classical.byContradiction fun hn => hnew ⟨j, hj, hn⟩
  by_cases hA : (w.store r.entry.key.peer).anchor < ((w.fillToTop r page X4).raised).anchor
  · exact Or.inr (Or.inl ⟨hA, hao.synced _, Space.main, mem_mainViews.mp hpv⟩)
  have hAe : ((w.fillToTop r page X4).raised).anchor ≤ (w.store r.entry.key.peer).anchor := Nat.le_of_not_lt hA
  have hiT : i ≤ topId := by
    obtain ⟨x, hx, _, hi2⟩ := hsi
    have := h.holes _ x hx
    unfold WellHole at this; omega
  have hcov : ∀ sp j, j ≤ topId → ((w.fillToTop r page X4).raised).holeIn sp j →
      (w.store r.entry.key.peer).holeIn sp j := by
    by_cases hspm : r.entry.sp = Space.main
    · have hsh := commitMain_shape w.spacesOf (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
        (r.gone.getD []) r.ids closed r.newest
      rw [hspm] at hX4
      rw [hX4] at hsh
      have hc := commitMain_cover hsh hfresh
      intro sp' j _ h'
      rw [holeIn_raised] at h'
      rcases fillToTop_cases w r page X4 with he | ⟨n, hn, he⟩
      · rw [he] at h'; exact hc sp' j h'
      · have h5 : n ≤ ((w.fillToTop r page X4).raised).anchor := by
          refine Nat.le_trans ?_ (anchor_le_raised _)
          rw [he, raiseTo_anchor _ hn]; omega
        rw [he, holeIn_raiseTo, copyMainHoles_empty _ (by omega)] at h'
        exact hc sp' j h'
    · have hsh := commitOther_shape w.spacesOf hspm (!w.reconciles r.entry.key.peer) (w.store r.entry.key.peer) page
        (r.gone.getD []) r.ids closed r.newest
      rw [hX4] at hsh
      have hc := commitOther_cover hspm hX4.symm hsh hfresh (fun j hj => h.recSpaces r hrm j (hpsub j hj))
      intro sp' j _ h'
      rw [holeIn_raised, fillToTop_other w hspm] at h'
      exact hc sp' j h'
  exact Or.inr (Or.inr ⟨hcov, Space.main, mem_mainViews.mp hpv, i, hiT, (holeIn_main _ i).mpr hsi,
    fun h' => hxi ((holeIn_main _ i).mp h')⟩)

/-- A commit lowers the measure, or leaves no more to validate. -/
theorem vV_commit {w : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) (hu : UnvOk w)
    (hn : w.viewing.Nodup) (t : Token)
    (plan : Plan Token) (hnd : ∀ q, ((w.commit t plan).store q).stored.Nodup) :
    MLt (mu (w.commit t plan)) (mu w) ∨ vV (w.commit t plan) ≤ vV w := by
  revert hnd
  unfold HistoryWorld.commit
  rcases hr : plan.content.bind w.record? with _ | r
  · intro _; exact Or.inr (vV_congr rfl rfl)
  · obtain ⟨c, _, hrec⟩ := Option.bind_eq_some_iff.mp hr
    obtain ⟨hrm, hrt⟩ := record?_mem hrec
    have hf := firstRec_of_record? hrec
    simp only []
    cases hval : r.entry.shape.validates
    · simp only [Bool.false_eq_true, ↓reduceIte]
      cases hg : (r.gaps != w.gaps)
      · simp only [Bool.false_eq_true, ↓reduceIte]
        have hg' : r.gaps = w.gaps := by simpa using hg
        cases hok : w.closeOk r plan.closed
        · simp only [Bool.false_eq_true, ↓reduceIte]; intro _; exact Or.inr (vV_congr rfl rfl)
        · simp only [↓reduceIte]; intro hnd
          exact fresh_vV (W := _) h hi hao hu hn hrm hg' rfl rfl rfl rfl rfl rfl rfl (hnd r.entry.key.peer)
      · simp only [↓reduceIte]
        have hg' : r.gaps ≠ w.gaps := by simpa using hg
        cases hok : w.staleCloseOk r plan.closed
        · simp only [Bool.false_eq_true, ↓reduceIte]; intro _; exact Or.inr (vV_congr rfl rfl)
        · simp only [↓reduceIte]; intro _
          refine Or.inl (mlt_mk1 ?_)
          show staleReqN _ + staleRecN _ _ < staleReqN w + staleRecN w.gaps w.answered
          simp only [staleReqN]
          have := staleRecN_filter_lt (g := w.gaps) hf hg'
          simp only [HistoryWorld.writeStore, HistoryWorld.setStore] at this ⊢
          omega
    · simp only [↓reduceIte]
      cases hg : (r.gaps != w.gaps)
      · simp only [Bool.false_eq_true, ↓reduceIte]; intro _
        right
        refine vV_step (p := r.entry.key.peer) hn rfl (fun q hq => ?_) (fun _ => ?_)
        · show (w.setStore _ _).store q = _
          rw [store_setStore]; simp [hq]
        · show uCount ((w.setStore _ _).store _) ≤ _
          rw [store_setStore_same, uCount_raised, uCount_mainEq (validateStoreAll_mainEq _ _ _ _ _)]
          exact uCount_validate (hu _) _ _ _
      · simp only [↓reduceIte]; intro _; exact Or.inr (vV_congr rfl rfl)

theorem vV_perform {w : HistoryWorld} (h : HolesOk w) (hi : HInv w) (hao : AnchorOk w) (hu : UnvOk w)
    (hn : w.viewing.Nodup)
    (e : History.Effect Token) (hnd : ∀ q, ((w.performEffect e).store q).stored.Nodup) :
    MLt (mu (w.performEffect e)) (mu w) ∨ vV (w.performEffect e) ≤ vV w := by
  cases e with
  | commit t plan => exact vV_commit h hi hao hu hn t plan hnd
  | send => exact Or.inr (vV_congr rfl rfl)
  | startTimer => exact Or.inr (vV_congr rfl rfl)
  | cancel => exact Or.inr (vV_congr rfl rfl)
  | readCandidates t entry closed ids content =>
    obtain ⟨an, cs, _, heq⟩ := readCandidates_shape w t entry closed ids content
    rw [heq]; exact Or.inr (vV_congr rfl rfl)
  | confirm t entry batch content =>
    obtain ⟨an, _, heq⟩ := confirm_shape w t entry batch content
    rw [heq]; exact Or.inr (vV_congr rfl rfl)

theorem vV_feed (w : HistoryWorld) (x : History.Input Token) : vV (w.feed x) ≤ vV w :=
  vV_congr (feed_stores w x).1 (feed_stores w x).2

/-- No quiescent step raises the pair (`mu`, `vV`): it lowers `mu`, or leaves no more to validate. -/
theorem vStep {w w' : HistoryWorld} (hr : HReachable w) {c : HChoice} (hq : c.quiescent = true)
    (hn : w.next c = some w') : MLt (mu w') (mu w) ∨ vV w' ≤ vV w := by
  have hh := holesOk_always hr
  have hinv := hInvAll_always hr
  have hu := unvOk_always hr
  have hnd := viewing_nodup hr
  have hnd' := (holesOk_always (HReachable.step hr hn)).stored
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact vV_perform (w := { w with effects := w.effects.eraseIdx i })
      ⟨hh.holes, hh.stored, hh.ids, hh.idsTop, hh.spaces, hh.recSpaces⟩ (hinv.1.congr rfl rfl rfl rfl rfl rfl)
      (hinv.2.2.keep rfl rfl rfl hinv.2.2.sent (fun r hr => ⟨r, hr, rfl, rfl, rfl, rfl⟩) rfl) (hu.congr rfl) hnd e hnd'
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact Or.inr (vV_congr rfl rfl)
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases hrr : content.bind w.record? with
    | none => simp only [hrr]; exact Or.inr (vV_congr rfl rfl)
    | some r => simp only [hrr]; exact Or.inr (vV_congr rfl rfl)
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      exact Or.inr (vV_feed { w with inbox := w.inbox.eraseIdx i } x)
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact Or.inr (vV_congr rfl rfl)
  | want peer sp =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact Or.inr (vV_feed w _)
    · cases hn
  | unlink =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact Or.inr (vV_feed w _)
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact Or.inr (vV_feed w _)
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact Or.inr (vV_feed w _)
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact Or.inr (vV_feed w _)
  | deliverOwed peer more =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
    · rename_i b rest hbr
      cases hn
      obtain ⟨hcm, hcp⟩ := chat?_mem hc
      have hst : ∀ q, (w.writeStore peer (({ w.store peer with behind := (b :: rest).drop (more + 1) } : HStore).deliverAll
          w.spacesOf (((b :: rest).take (more + 1)).filter c.server.contains))).store q =
          if q = peer then (({ w.store peer with behind := (b :: rest).drop (more + 1) } : HStore).deliverAll w.spacesOf
            (((b :: rest).take (more + 1)).filter c.server.contains)).raised else w.store q :=
        fun q => store_setStore _ _ _ _
      have hb : ∀ (t : HStore) (xs : List Nat), (t.deliverAll w.spacesOf xs).behind = t.behind := fun t xs => by
        rw [(deliverAll_mainEq t w.spacesOf xs).behind, deliverInOrder_behind]
      refine Or.inl (mlt_mk2 (Nat.le_refl _) ?_)
      refine owingN_lt rfl (fun d _ => ?_) hcm ?_
      · show (HistoryWorld.store _ d.peer).behind.length ≤ (w.store d.peer).behind.length
        rw [hst]; split
        · rename_i hdp
          rw [raised_behind, hb, hdp, hbr]; simp only [List.length_drop, List.length_cons]; omega
        · exact Nat.le_refl _
      · show (HistoryWorld.store _ c.peer).behind.length < (w.store c.peer).behind.length
        rw [hst, hcp]; simp only [ite_true]; rw [raised_behind, hb, hbr]
        simp only [List.length_drop, List.length_cons]; omega
  | fail => simp [HChoice.quiescent] at hq
  | confirmFail => simp [HChoice.quiescent] at hq
  | viewOn => simp [HChoice.quiescent] at hq
  | viewOff => simp [HChoice.quiescent] at hq
  | newMessage => simp [HChoice.quiescent] at hq
  | newMessages => simp [HChoice.quiescent] at hq
  | delete => simp [HChoice.quiescent] at hq
  | gap => simp [HChoice.quiescent] at hq
  | missed => simp [HChoice.quiescent] at hq
  | foreignWrite => simp [HChoice.quiescent] at hq
  | tooLong => simp [HChoice.quiescent] at hq
  | resetPastNoTop => simp [HChoice.quiescent] at hq
  | resetPast => simp [HChoice.quiescent] at hq
  | channelReset => simp [HChoice.quiescent] at hq
  | dialogTop => simp [HChoice.quiescent] at hq
  | link => simp [HChoice.quiescent] at hq

/-- Along a quiescent run the pair (`mu`, `vV`) never rises. -/
theorem HQRun.lex {w w' : HistoryWorld} (r : HQRun w w') (h : HReachable w) :
    MLt (mu w') (mu w) ∨ (mu w' = mu w ∧ vV w' ≤ vV w) := by
  induction r with
  | refl => exact Or.inr ⟨rfl, Nat.le_refl _⟩
  | step hq hn rest ih =>
    have h1 := vStep h hq hn
    have hm := ((HQRun.single hq hn).measure h).1
    rcases ih (.step h hn) with h2 | ⟨h2, h3⟩
    · exact Or.inl (h2.trans_le hm)
    · rw [h2]
      rcases h1 with h1 | h1
      · exact Or.inl h1
      · rcases hm with hm | hm
        · exact Or.inl hm
        · exact Or.inr ⟨hm, by omega⟩

theorem lex_step {A B C : Nat × Nat × Nat × Nat × Nat} {a b c : Nat} (h1 : MLe A B) (h2 : MLt B C ∨ (B = C ∧ b ≤ c))
    (h3 : a < b) : MLt A C ∨ (A = C ∧ a < c) := by
  rcases h2 with h2 | ⟨h2, h4⟩
  · exact Or.inl (h1.trans_lt h2)
  · subst h2
    rcases h1 with h1 | h1
    · exact Or.inl h1
    · exact Or.inr ⟨h1, by omega⟩

theorem lex_comb {A B C : Nat × Nat × Nat × Nat × Nat} {a b c : Nat} (h1 : MLt B C ∨ (B = C ∧ b ≤ c))
    (h2 : MLt A B ∨ (A = B ∧ a < b)) : MLt A C ∨ (A = C ∧ a < c) := by
  rcases h2 with h2 | ⟨h2, h3⟩
  · rcases h1 with h1 | ⟨h1, _⟩
    · exact Or.inl (h2.trans_le (Or.inl h1))
    · subst h1; exact Or.inl h2
  · subst h2
    rcases h1 with h1 | ⟨h1, h4⟩
    · exact Or.inl h1
    · exact Or.inr ⟨h1, by omega⟩

/-! ### From a settled world: a revalidation fill starts alone -/

theorem validations_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry} (he : e ∈ w.validations) :
    (Source.validation, e) ∈ s.wanted := by
  simp only [HistoryWorld.validations, hc, Option.map_some, Option.getD_some, List.mem_filterMap] at he
  obtain ⟨⟨src, e'⟩, hm, hx⟩ := he
  split at hx
  · rename_i hs; simp at hs hx; subst hs; subst hx; exact hm
  · cases hx

theorem validations_of_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry}
    (he : (Source.validation, e) ∈ s.wanted) : e ∈ w.validations := by
  simp only [HistoryWorld.validations, hc, Option.map_some, Option.getD_some, List.mem_filterMap]
  exact ⟨(.validation, e), he, by simp⟩

theorem phase_validate {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} (P : Pre w0 w s)
    (hp : p ∈ mainViews w) (hve : w.validationEntry p = some e) (hnw : e ∉ w.validations) :
    ∃ w', HQRun w w' ∧ Started w0 w' e := by
  have m := (hmInv_always P.reach).on s P.core
  have hn : w.next (.validate p) = some (w.feed (.wanted .validation e)) := by
    simp [HistoryWorld.next, P.core, mem_mainViews.mp hp, hve, hnw]
  have run := HQRun.single rfl hn
  rw [feed_some _ _ P.core] at run
  have hns : (Source.validation, e) ∉ s.wanted := fun h => hnw (validations_of_mem P.core h)
  let S1 : HState := { s with wanted := (.validation, e) :: s.wanted }
  have hstep : s.step (.wanted .validation e) = S1.start := by
    simp only [State.step, State.onWanted]
    rw [if_neg (by simpa using hns), if_neg (by decide)]
    -- Nothing runs, so nothing gives way to the want.
    have hpre : S1.preempt .validation e = Stepped.none S1 := by
      simp [State.preempt, S1, P.running]
    rw [hpre, hStart_andThen]
    rfl
  have hready : ∀ x ∈ S1.wanted, S1.ready x.1 x.2 = true → x.2 = e := by
    intro x hx hrx
    rcases List.mem_cons.mp hx with rfl | hx
    · rfl
    · have : S1.ready x.1 x.2 = s.ready x.1 x.2 := rfl
      rw [this, not_ready_of_idle m.facts.idle hx] at hrx; cases hrx
  rw [hstep] at run
  rcases start_only hready with ⟨src', hst⟩ | hst
  · rw [hst] at run
    exact ⟨_, run, started_mk P.running (run.reachable P.reach) (P.same.trans ⟨rfl, rfl, rfl, rfl⟩) P.effects P.requests
      P.confirms P.inbox (fun r hr => m.fresh_a r hr)⟩
  · rw [hst] at run
    have P' : Pre w0 { w with core := some S1, effects := w.effects ++ [] } S1 :=
      { reach := by simpa [Stepped.none] using run.reachable P.reach
        core := rfl
        effects := by simp [P.effects]
        requests := P.requests
        confirms := P.confirms
        inbox := P.inbox
        running := P.running
        same := P.same.trans ⟨rfl, rfl, rfl, rfl⟩ }
    have run' : HQRun w { w with core := some S1, effects := w.effects ++ [] } := by simpa [Stepped.none] using run
    have hew : (Source.validation, e) ∈ S1.wanted := List.mem_cons_self
    cases hpe : S1.isPaused e
    · obtain ⟨w', r', hst'⟩ := phase_backoff P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩
    · obtain ⟨w', r', hst'⟩ := phase_pause P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩

/-- From nothing in flight and nothing running, a viewed chat's revalidation fill starts alone. -/
theorem phaseV1 {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} (P : Pre w0 w s) (hp : p ∈ mainViews w)
    (hve : w.validationEntry p = some e) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  by_cases hw : e ∈ w.validations
  · have hew := validations_mem P.core hw
    cases hpe : s.isPaused e
    · exact phase_backoff P hew hpe
    · exact phase_pause P hew hpe
  · exact phase_validate P hp hve hw

/-! ### The revalidation fill's commit takes its highest id out -/

def vEntry (p hi f : Nat) : Entry :=
  { key := { peer := p, thread := none, space := 0 }, direction := .range hi f, count := hCount,
    shape := { implicit := true, reconciles := true, validates := true } }

theorem validationEntry_spec {w : HistoryWorld} {p : Nat} {e : Entry} (h : w.validationEntry p = some e) :
    ∃ hi lo, e = vEntry p hi (lo - 1) ∧ hi ∈ (w.store p).toValidate ∧ lo ≤ hi ∧ 0 < lo ∧ hi ≤ topId := by
  unfold HistoryWorld.validationEntry at h
  dsimp only at h
  cases hmx : listMax (w.store p).toValidate with
  | none => simp [hmx] at h
  | some hi =>
    cases hmn : listMin (w.store p).toValidate with
    | none => simp [hmx, hmn] at h
    | some lo =>
      simp only [hmx, hmn, Option.some.injEq] at h
      have hhi := listMax_mem hmx
      have hlo := listMin_mem hmn
      have hle := listMin_le hmn hi hhi
      have hlo' := (List.mem_filter.mp hlo).2
      have hhi' := (List.mem_filter.mp hhi).2
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hlo' hhi'
      exact ⟨hi, lo, h.symm, hhi, hle, hlo'.1.2, hhi'.2⟩

/-- A revalidation page justifies its whole run, from just below the batch's lowest id up to its highest (`implicit`). -/
theorem justified_v {S : List Nat} {p hi f : Nat} (htop : hi ≤ topId) (hf : f < hi) :
    ∃ x, closedBy (vEntry p hi f) (bounds (.range hi f) hCount)
        (pageOf S (.range hi f) (bounds (.range hi f) hCount)) none none false = (x, hi) ∧ x ≤ hi := by
  have hmin : min hi topId = hi := Nat.min_eq_left htop
  refine ⟨f, ?_, by omega⟩
  unfold closedBy
  split <;> simp [vEntry, bounds, show ¬ hi ≤ f by omega, hmin, show f ≤ hi by omega]

theorem edge_v {x hi f : Nat} (hf : f < hi) : edge (.range hi f) (x, hi) = hi := by
  simp only [edge]; split <;> omega

/-- The revalidation's commit: it settles an id to validate that its page holds, its confirmation found gone, or its
confirmation found still there, and it touches no hole: `hV` stays, `vV` drops. -/
theorem vV_validate_lt {W : HistoryWorld} (hu : UnvOk W) (hn : W.viewing.Nodup) {t : Token} {plan : Plan Token}
    {r : PageRec} (hrec : plan.content.bind W.record? = some r) (hval : r.entry.shape.validates = true)
    (hgap : r.gaps = W.gaps) {p : Nat} (hpeer : r.entry.key.peer = p) (hp : p ∈ mainViews W) {x : Nat}
    (hx : x ∈ (W.store p).toValidate)
    (hset : (x ∈ r.ids ∧ (p, x) ∉ W.deleted) ∨ x ∈ r.gone.getD [] ∨
      (x ∈ r.found.getD [] ∧ (p, x) ∉ W.deleted ∧ x ∈ (W.store p).stored ∧ x ∉ r.gone.getD [])) :
    vV (W.commit t plan) < vV W := by
  have hc : W.commit t plan = { W.writeStore p (validateStoreAll W.spacesOf (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
      ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
        !(r.gone.getD []).contains i)) with
      answered := W.answered.filter (·.token != r.token),
      inbox := W.inbox ++ [History.Input.committed t .applied] } := by
    unfold HistoryWorld.commit
    simp only [hrec, hval, ite_true, hgap, bne_self_eq_false, Bool.false_eq_true, ite_false, hpeer]
  rw [hc]
  generalize hV : validateStoreAll W.spacesOf (W.store p) (r.ids.filter fun i => !W.deleted.contains (p, i))
    (r.gone.getD []) ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
      !(r.gone.getD []).contains i) = V
  have hVc : uCount V = uCount (validateStore (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
      ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
        !(r.gone.getD []).contains i)) := by
    rw [← hV]; exact uCount_mainEq (validateStoreAll_mainEq _ _ _ _ _)
  have hst : ∀ q, q ≠ p → (W.setStore p V.raised).store q = W.store q := fun q hq => by
    rw [store_setStore]; simp [hq]
  have hsub := toValidate_sublist (s := W.store p) (s' := validateStore (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
      ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
        !(r.gone.getD []).contains i)) (hu p) rfl (fun _ hi => (List.mem_filter.mp hi).1) (fun i hs => by
      simp only [HStore.inHole, validateStore, List.any_append, Bool.or_eq_true] at hs ⊢; exact Or.inl hs)
  have hnot : x ∉ (validateStore (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD [])
      ((r.found.getD []).filter fun i => !W.deleted.contains (p, i) && (W.store p).stored.contains i &&
        !(r.gone.getD []).contains i)).toValidate := by
    intro hm
    have hu' := (List.mem_filter.mp hm).2
    simp only [validateStore, Bool.and_eq_true, List.contains_iff_mem, List.mem_filter, Bool.not_eq_true',
      decide_eq_true_eq] at hu'
    have h3 := hu'.1.1.1.2
    rcases hset with ⟨h1, h2⟩ | h1 | ⟨h1, h2, h4, h5⟩
    · have := h3.1.1; simp [h1, h2] at this
    · have := h3.2; simp [h1] at this
    · have := h3.1.2; simp [h1, h2, h4, h5] at this
  have hlt : uCount V < uCount (W.store p) := by rw [hVc]; exact sublist_length_lt hsub hx hnot
  have hs := sum_update (f := fun q => uCount ((W.setStore p V.raised).store q)) (g := fun q => uCount (W.store q))
    (p := p) (fun q hq => by simp only [hst q hq]) (mainViews W) (mainViews_nodup hn) hp
  simp only [store_setStore_same, uCount_raised] at hs
  show ((mainViews W).map fun q => uCount ((W.setStore p V.raised).store q)).sum < _
  unfold vV uV
  omega

/-- The last step of the revalidation fill: its commit performed. -/
theorem finish_validate {w W : HistoryWorld} (run : HQRun w W) (hreach : HReachable w) {t : Token}
    {plan : Plan Token} (heff : W.effects = [.commit t plan]) {r : PageRec} (hcont : plan.content = some r.token)
    (hrec : W.record? r.token = some r) (hval : r.entry.shape.validates = true) (hgap : r.gaps = W.gaps) {p : Nat}
    (hpeer : r.entry.key.peer = p) (hp : p ∈ mainViews W) {x : Nat} (hx : x ∈ (W.store p).toValidate)
    (hset : (x ∈ r.ids ∧ (p, x) ∉ W.deleted) ∨ x ∈ r.gone.getD [] ∨
      (x ∈ r.found.getD [] ∧ (p, x) ∉ W.deleted ∧ x ∈ (W.store p).stored ∧ x ∉ r.gone.getD [])) :
    ∃ w', HQRun w w' ∧ (MLt (mu w') (mu w) ∨ (mu w' = mu w ∧ vV w' < vV w)) := by
  have hreachW := run.reachable hreach
  have hn := perform_single heff
  have hlex := run.lex hreach
  have hlt := vV_validate_lt (W := { W with effects := [] }) ((unvOk_always hreachW).congr rfl)
    (show ({ W with effects := [] } : HistoryWorld).viewing.Nodup from (viewing_nodup hreachW : W.viewing.Nodup))
    (t := t) (plan := plan) (r := r) (by simp only [hcont, Option.bind_some]; exact hrec) hval hgap hpeer hp hx hset
  have hm := ((HQRun.single rfl hn).measure hreachW).1
  refine ⟨_, run.trans (.single rfl hn), ?_⟩
  have h2 : vV ({ W with effects := [] } : HistoryWorld) = vV W := rfl
  rw [h2] at hlt
  exact lex_step hm hlex hlt

/-- The revalidation fill, started alone: its commit takes the batch's highest id out of what there is to validate. -/
theorem phaseV2 {w0 w : HistoryWorld} {p hi f : Nat} (St : Started w0 w (vEntry p hi f)) (hp : p ∈ mainViews w)
    (hhi : hi ∈ (w.store p).toValidate) (hf : f < hi) (htop : hi ≤ topId) :
    ∃ w', HQRun w w' ∧ (MLt (mu w') (mu w) ∨ (mu w' = mu w ∧ vV w' < vV w)) := by
  have hh := holesOk_always St.reach
  have hinv := (hInv_always St.reach).1
  have hhs : hi ∈ (w.store p).stored := (List.mem_filter.mp hhi).1
  have hnd : (p, hi) ∉ w.deleted := fun hd => (hinv.deletedOff p hi hd).2.1 hhs
  obtain ⟨s, f', k, hrun, hfe, hk, hnt, hans, hcf0, run⟩ := phase2_prefix St
  obtain ⟨x, hJ, hxh⟩ := justified_v (S := w.serverIn p Space.main) (p := p) htop hf
  have hstep : s.step (p2Answer w f'.token (vEntry p hi f)) = s.afterPage f' (some f'.token)
      (x, hi) (p2Ids w (vEntry p hi f)) k := by
    have := step_answered hrun hk f'.token (p2Ids w (vEntry p hi f))
      (serverTotal (w.serverIn (vEntry p hi f).key.peer (vEntry p hi f).sp))
      (serverOffset (w.serverIn (vEntry p hi f).key.peer (vEntry p hi f).sp) (vEntry p hi f).direction)
    rw [hfe, closedBy_range_counts (vEntry p hi f) _ _ _ _ none none rfl] at this
    rw [← hJ]
    exact this
  have hJr : (p2Rec w f'.token (vEntry p hi f)).justified = (x, hi) := by
    unfold PageRec.justified
    rw [closedBy_range_counts (p2Rec w f'.token (vEntry p hi f)).entry _ _ _ _ none none rfl]
    exact hJ
  have hrec : (p2World3 w s f'.token (vEntry p hi f)).record? f'.token = some (p2Rec w f'.token (vEntry p hi f)) :=
    record_app (w := p2World3 w s f'.token (vEntry p hi f)) (r := p2Rec w f'.token (vEntry p hi f))
      (A := w.answered) rfl hans
  have hsame3 : Same w (p2World3 w s f'.token (vEntry p hi f)) := ⟨rfl, rfl, rfl, rfl⟩
  have hreach3 := run.reachable St.reach
  have hW3core : (p2World3 w s f'.token (vEntry p hi f)).core =
      some (s.replace f' (.reading (some f'.token) (x, hi) k)) := by
    simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [vEntry]
  have hW3eff : (p2World3 w s f'.token (vEntry p hi f)).effects =
      [.readCandidates s.token (vEntry p hi f) (x, hi) (p2Ids w (vEntry p hi f)) (some f'.token)] := by
    simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [vEntry]
  have hrecV3 : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).record? f'.token =
      some (p2Rec w f'.token (vEntry p hi f)) := hrec
  have h4 := readCandidates_found hrecV3 s.token (vEntry p hi f) (x, hi) (p2Ids w (vEntry p hi f))
  have hn4 : (p2World3 w s f'.token (vEntry p hi f)).next (.perform 0) = some
      (({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).performEffect
        (.readCandidates s.token (vEntry p hi f) (x, hi) (p2Ids w (vEntry p hi f)) (some f'.token))) := by
    simp [HistoryWorld.next, hW3eff]
  rw [h4] at hn4
  have hV3same : Same w ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld) :=
    hsame3.trans ⟨rfl, rfl, rfl, rfl⟩
  have hV3ans : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).answered =
      w.answered ++ [p2Rec w f'.token (vEntry p hi f)] := rfl
  have hV3core : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).core =
      some (s.replace f' (.reading (some f'.token) (x, hi) k)) := hW3core
  have hV3gaps : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).gaps = w.gaps := rfl
  have hV3del : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).deleted = w.deleted := rfl
  have hV3inbox : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).inbox = [] := rfl
  have hV3conf : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).confirms = [] := hcf0
  have hV3eff : ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld).effects = [] := rfl
  have run4 := run.trans (.single rfl hn4)
  generalize ({ p2World3 w s f'.token (vEntry p hi f) with effects := [] } : HistoryWorld) = V3
    at hn4 hV3same hV3ans hV3core hV3gaps hV3del hrecV3 hV3inbox hV3conf hV3eff run4
  generalize hR0 : p2Rec w f'.token (vEntry p hi f) = R0 at hn4 hV3ans hrecV3 hJr run4
  have hR0tok : R0.token = f'.token := by rw [← hR0]; rfl
  have hR0gaps : R0.gaps = w.gaps := by rw [← hR0]; rfl
  have hR0peer : R0.entry.key.peer = p := by rw [← hR0]; rfl
  have hR0val : R0.entry.shape.validates = true := by rw [← hR0]; rfl
  have hR0ids : R0.ids = p2Ids w (vEntry p hi f) := by rw [← hR0]; rfl
  have hR0entry : R0.entry = vEntry p hi f := by rw [← hR0]; rfl
  have hans0 : ∀ q ∈ w.answered, q.token ≠ R0.token := fun q hq => by rw [hR0tok]; exact hans q hq
  have hstV3 : (V3.store p).stored.Nodup := by rw [hV3same.store]; exact hh.stored p
  generalize hC : candsOf V3 R0 = C at hn4 run4
  have hCin : ∀ c ∈ C, x ≤ c ∧ c ≤ hi := by
    intro c hc
    rw [← hC] at hc
    simp only [candsOf, List.mem_filter, hJr, inRange, Bool.and_eq_true, decide_eq_true_eq] at hc
    exact hc.2.1.2
  have hCnd : C.Nodup := by
    rw [← hC]; unfold candsOf; rw [hR0peer]; exact hstV3.sublist List.filter_sublist
  have hC' : C.filter (inRange (x, hi)) = C :=
    List.filter_eq_self.mpr (fun c hc => by have := hCin c hc; simp [inRange]; omega)
  rw [hC'] at hn4 run4
  -- the batch's highest id: in the page, or a candidate
  have hhiC : hi ∉ R0.ids → hi ∈ C := by
    intro hni
    rw [← hC]
    simp only [candsOf, List.mem_filter, hJr, inRange, Bool.and_eq_true, decide_eq_true_eq, hR0peer,
      Bool.not_eq_true']
    rw [hV3same.store]
    refine ⟨hhs, ⟨?_, hxh, Nat.le_refl _⟩, by simpa using hni⟩
    rw [hR0entry]
    show (V3.spacesOf hi).contains Space.main = true
    simpa using spacesOf_main V3 hi
  have hs1 := replace_single hrun (.reading (some f'.token) (x, hi) k)
  have hW4core : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).core = some (s.replace f' (.reading (some f'.token) (x, hi) k)) := hV3core
  have hW4inbox : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).inbox = [.candidates s.token C] := by simp [hV3inbox]
  have hW4ans : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).answered = w.answered ++ [{ R0 with cands := some C }] := setRecord_app hV3ans hans0 rfl
  have hW4same : Same w ({ V3.setRecord { R0 with cands := some C } with
      inbox := V3.inbox ++ [.candidates s.token C] } : HistoryWorld) := hV3same.trans ⟨rfl, rfl, rfl, rfl⟩
  have hW4eff : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).effects = [] := hV3eff
  have hW4conf : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).confirms = [] := hV3conf
  have hW4gaps : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).gaps = w.gaps := hV3gaps
  have hW4del : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld).deleted = w.deleted := hV3del
  generalize ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
      HistoryWorld) = W4 at hn4 hW4core hW4inbox hW4ans hW4same hW4eff hW4conf hW4gaps hW4del run4
  have hn5 := deliver_single hW4core hW4inbox
  have hstep5 := step_candidates hs1.1 (rfl : ({ f' with token := s.token, stage := .reading (some f'.token) (x, hi) k } :
    Fill Token).stage = _) C
  have run5 := run4.trans (.single rfl hn5)
  have hsame5 : Same w (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)) :=
    hW4same.trans ⟨rfl, rfl, rfl, rfl⟩
  have hdel5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).deleted =
      w.deleted := hW4del
  have hgaps5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).gaps =
      w.gaps := hW4gaps
  cases hCe : C with
  | nil =>
    have hhiR : hi ∈ R0.ids := Classical.byContradiction fun h => by have := hhiC h; rw [hCe] at this; simp at this
    have heff5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token [])).effects =
        [.commit (s.replace f' (.reading (some f'.token) (x, hi) k)).token
          { entry := vEntry p hi f, content := some f'.token, closed := (x, hi), gone := [] }] := by
      simp only [fedWorld]; rw [hCe] at hstep5; rw [hstep5]; simp [State.onCandidates, hW4eff, hfe]
    have hrec5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token [])).record?
        ({ R0 with cands := some [] } : PageRec).token = some { R0 with cands := some [] } := by
      rw [hCe] at hW4ans; exact record_app hW4ans hans0
    rw [hCe] at run5 hsame5 hdel5 hgaps5
    exact finish_validate run5 St.reach heff5 (by simp [hR0tok]) hrec5 hR0val (by rw [hgaps5]; exact hR0gaps)
      hR0peer (by rw [mainViews_congr hsame5.viewing]; exact hp) (by rw [hsame5.store]; exact hhi)
      (Or.inl ⟨hhiR, by rw [hdel5]; exact hnd⟩)
  | cons c0 rest =>
    have hCne : C.isEmpty = false := by rw [hCe]; rfl
    generalize hP : confirmPlan (.range hi f) (x, hi) C confirmationLimit = P
    obtain ⟨batch, cut⟩ := P
    have hbatch : batch = (orderByDistance hi C).take (max 1 confirmationLimit) := by
      have := congrArg Prod.fst hP
      simp only [confirmPlan, edge_v hf] at this
      exact this.symm
    have heff5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).effects =
        [.confirm (s.replace f' (.reading (some f'.token) (x, hi) k)).token (vEntry p hi f) batch
          (some f'.token)] := by
      simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hW4eff, hfe, vEntry, hP]
    have hcore5 : (fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C)).core =
        some ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k)) := by
      simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hfe, vEntry, hP]
    have hans1 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C } : PageRec).token := hans0
    have hrecV5 : ({ fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C) with
        effects := [] } : HistoryWorld).record? f'.token = some { R0 with cands := some C } := by
      have := record_app (w := { fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k))
        (.candidates s.token C) with effects := [] }) hW4ans hans1
      rw [← hR0tok]
      exact this
    have hn6 := perform_single heff5
    rw [confirm_found hrecV5] at hn6
    have run6 := run5.trans (.single rfl hn6)
    generalize hW6 : ({ ({ fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C) with
        effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
        confirms := ({ fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).confirms ++
          [((s.replace f' (.reading (some f'.token) (x, hi) k)).token, some f'.token, (vEntry p hi f).key.peer,
            batch)] } : HistoryWorld) = W6 at hn6 run6
    have hW6conf : W6.confirms = [((s.replace f' (.reading (some f'.token) (x, hi) k)).token, some f'.token, p,
        batch)] := by rw [← hW6]; simp [fedWorld, hW4conf, vEntry]
    have hW6ans : W6.answered = w.answered ++ [{ R0 with cands := some C, batch := batch, gone := none }] := by
      rw [← hW6]
      exact setRecord_app (w := { fedWorld W4 (s.replace f' (.reading (some f'.token) (x, hi) k))
        (.candidates s.token C) with effects := [] }) hW4ans hans1 rfl
    have hW6core : W6.core = some ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
        { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
        (.confirming (some f'.token) cut k)) := by rw [← hW6]; exact hcore5
    have hW6same : Same w W6 := by rw [← hW6]; exact hsame5.trans ⟨rfl, rfl, rfl, rfl⟩
    have hW6gaps : W6.gaps = w.gaps := by rw [← hW6]; exact hgaps5
    have hW6del : W6.deleted = w.deleted := by rw [← hW6]; exact hdel5
    have hW6eff : W6.effects = [] := by rw [← hW6]; rfl
    have hW6inbox : W6.inbox = [] := by rw [← hW6]; rfl
    have hans2 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := none } :
        PageRec).token := hans0
    have hrecW6 : W6.record? f'.token = some { R0 with cands := some C, batch := batch, gone := none } := by
      have := record_app hW6ans hans2
      rw [← hR0tok]; exact this
    have hn7 := confirmAnswer_found hrecW6 hW6conf
    have run7 := run6.trans (.single rfl hn7)
    have hGdef : goneOf W6 { R0 with cands := some C, batch := batch, gone := none } batch =
        batch.filter fun id => !(w.serverIds p).contains id && (w.store p).stored.contains id := by
      simp only [goneOf, hR0peer, HistoryWorld.serverIds, HistoryWorld.chat?, hW6same.chats, HistoryWorld.store,
        hW6same.stores]
    have hFdef : foundOf W6 { R0 with cands := some C, batch := batch, gone := none } batch =
        batch.filter fun id => (w.serverIds p).contains id := by
      simp only [foundOf, hR0peer, HistoryWorld.serverIds, HistoryWorld.chat?, hW6same.chats]
    generalize hG : goneOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = G at hn7 run7 hGdef
    generalize hFD : foundOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = FD at hn7 run7 hFdef
    have hW7core : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).core = some ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k)) := hW6core
    have hW7inbox : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).inbox = [.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G] := by
      simp [answeredWorld, HistoryWorld.setRecord, hW6inbox]
    have hW7ans : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).answered = w.answered ++ [{ R0 with cands := some C, batch := batch, gone := some G, found := some FD }] :=
      setRecord_app hW6ans hans2 rfl
    have hW7same : Same w (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G) := hW6same.trans ⟨rfl, rfl, rfl, rfl⟩
    have hW7eff : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).effects = [] := hW6eff
    have hW7gaps : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).gaps = w.gaps := hW6gaps
    have hW7del : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G).deleted = w.deleted := hW6del
    generalize (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
        (s.replace f' (.reading (some f'.token) (x, hi) k)).token G) = W7 at hn7 run7 hW7core hW7inbox hW7ans hW7same hW7eff hW7gaps hW7del
    have hn8 := deliver_single hW7core hW7inbox
    have run8 := run7.trans (.single rfl hn8)
    have hs2 := replace_single hs1.1 (.confirming (some f'.token) cut k)
    have hstep8 := step_confirmed hs2.1 rfl G
    have heff8 : (fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k))
        (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)).effects =
        [.commit ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k)).token
          { entry := vEntry p hi f, content := some f'.token, closed := cut, gone := G }] := by
      simp only [fedWorld]; rw [hstep8]; simp [State.onConfirmed, hW7eff, hfe]
    have hans3 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := some G, found := some FD } :
        PageRec).token := hans0
    have hrec8 := record_app (w := fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k))
        (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)) hW7ans hans3
    have hsame8 : Same w (fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
          { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
          (.confirming (some f'.token) cut k))
        (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)) := hW7same.trans ⟨rfl, rfl, rfl, rfl⟩
    -- the highest id: the page holds it, or it was asked and found gone or still there
    have hset : (hi ∈ R0.ids ∧ (p, hi) ∉ w.deleted) ∨ hi ∈ G ∨
        (hi ∈ FD ∧ (p, hi) ∉ w.deleted ∧ hi ∈ (w.store p).stored ∧ hi ∉ G) := by
      by_cases hiR : hi ∈ R0.ids
      · exact Or.inl ⟨hiR, hnd⟩
      · have hiC := hhiC hiR
        have hib : hi ∈ batch := by
          rw [hbatch]
          obtain ⟨rest', hr'⟩ := head_orderByDistance hi C hiC
          rw [hr']
          have : max 1 confirmationLimit = (max 1 confirmationLimit - 1) + 1 := by omega
          rw [this, List.take_succ_cons]; exact List.mem_cons_self
        rw [hGdef, hFdef]
        by_cases hsv : hi ∈ w.serverIds p
        · right; right
          refine ⟨List.mem_filter.mpr ⟨hib, by simpa using hsv⟩, hnd, hhs, fun hg => ?_⟩
          have := (List.mem_filter.mp hg).2
          simp [hsv] at this
        · right; left
          exact List.mem_filter.mpr ⟨hib, by simp [hsv, hhs]⟩
    exact finish_validate run8 St.reach heff8 (by simp [hR0tok]) hrec8 hR0val (by exact hR0gaps.trans hW7gaps.symm)
      hR0peer (by rw [mainViews_congr hsame8.viewing]; exact hp) (by rw [hsame8.store]; exact hhi)
      (by
        have hd8 : (fedWorld W7 ((s.replace f' (.reading (some f'.token) (x, hi) k)).replace
            { f' with token := s.token, stage := .reading (some f'.token) (x, hi) k }
            (.confirming (some f'.token) cut k))
            (.confirmed (s.replace f' (.reading (some f'.token) (x, hi) k)).token G)).deleted = w.deleted := hW7del
        rw [hd8, hsame8.store]
        simpa using hset)

/-! ### The theorem -/

theorem validationEntry_some {w : HistoryWorld} {p : Nat} (h : (w.store p).toValidate ≠ []) :
    ∃ e, w.validationEntry p = some e := by
  unfold HistoryWorld.validationEntry
  dsimp only
  cases hl : (w.store p).toValidate with
  | nil => exact absurd hl h
  | cons x rest => simp [listMax, listMin]

/-- Every viewed space without holes, and nothing left to revalidate in a chat viewed in its main history. -/
def Revalidated (w : HistoryWorld) : Prop :=
  HistorySynced.b w = true ∧ ∀ p ∈ mainViews w, (w.store p).toValidate = []

theorem revalidated_aux (M : Nat × Nat × Nat × Nat × Nat) : ∀ (w : HistoryWorld), mu w = M → ∀ (b : Nat), vV w < b →
    HReachable w → w.core.isSome = true → ∃ w', HQRun w w' ∧ Revalidated w' := by
  induction M using WellFounded.induction mlt_wf with
  | _ M ihM =>
    intro w hM b hb h hc
    induction b generalizing w with
    | zero => exact absurd hb (Nat.not_lt_zero _)
    | succ b ihb =>
      obtain ⟨w1, r1, hset, hc1⟩ := hDrain (tfCount w + 1) w (Nat.lt_succ_self _) (drainW w + 1) (Nat.lt_succ_self _) h hc
      have h1 := r1.reachable h
      have lex1 := r1.lex h
      obtain ⟨s1, hcs1⟩ := Option.isSome_iff_exists.mp hc1
      have m := (hmInv_always h1).on s1 hcs1
      have P : Pre w1 w1 s1 := ⟨h1, hcs1, hset.1, hset.2.1, hset.2.2.1, hset.2.2.2.1, settled_running m hset,
        Same.refl w1⟩
      -- whichever round comes next, it ends lower in the pair; recurse on it
      have next : ∀ w3, HQRun w1 w3 → (MLt (mu w3) (mu w1) ∨ (mu w3 = mu w1 ∧ vV w3 < vV w1)) →
          ∃ w', HQRun w w' ∧ Revalidated w' := by
        intro w3 r3 hl3
        have r := r1.trans r3
        have h3 := r.reachable h
        have hc3 := r.core hc
        rcases lex_comb lex1 hl3 with hlt | ⟨heq, hv⟩
        · obtain ⟨w4, r4, hs4⟩ := ihM (mu w3) (by rw [← hM]; exact hlt) w3 rfl (vV w3 + 1) (Nat.lt_succ_self _)
            h3 hc3
          exact ⟨w4, r.trans r4, hs4⟩
        · obtain ⟨w4, r4, hs4⟩ := ihb w3 (by rw [heq, hM]) (by omega) h3 hc3
          exact ⟨w4, r.trans r4, hs4⟩
      rcases synced_or_hole w1 with hs | ⟨⟨p, sp⟩, hp, hne⟩
      · by_cases hv : ∃ p ∈ mainViews w1, (w1.store p).toValidate ≠ []
        · obtain ⟨p, hp, hne⟩ := hv
          obtain ⟨e, hve⟩ := validationEntry_some hne
          obtain ⟨hi, lo, rfl, hhi, hle, hlo, htop⟩ := validationEntry_spec hve
          obtain ⟨w2, r2, St⟩ := phaseV1 P hp hve
          obtain ⟨w3, r3, hl3⟩ := phaseV2 St (by rw [mainViews_congr St.same.viewing]; exact hp)
            (by rw [St.same.store]; exact hhi)
            (by omega) htop
          exact next w3 (r2.trans r3) (lex_comb (r2.lex h1) hl3)
        · refine ⟨w1, r1, hs, fun p hp => ?_⟩
          exact Classical.byContradiction fun hne => hv ⟨p, hp, hne⟩
      · obtain ⟨hs0, hhole, hfh⟩ := firstHole_spec hne
        obtain ⟨w2, r2, St⟩ := phase1 P hp hfh
        obtain ⟨w3, r3, hlt⟩ := phase2 St hp hhole rfl
        exact next w3 (r2.trans r3) (Or.inl (hlt.trans_le (r2.measure h1).1))

/-- Revalidation's liveness (M5b Task 4; per space, Task 3): from every reachable world whose core runs, quiescent steps
(performs, answers, confirmation answers, deliveries, timers, the host's wants, revalidations among them, and withdrawn
links) reach one where every viewed space has no hole and no chat viewed in its main history has a stored id left
unverified outside its holes. A gap, a failure, a deletion or a new message is
not needed for it, and no view changes. -/
theorem history_revalidated_reachable {w : HistoryWorld} (h : HReachable w) (hc : w.core.isSome = true) :
    ∃ w', HQRun w w' ∧ Revalidated w' :=
  revalidated_aux (mu w) w rfl (vV w + 1) (Nat.lt_succ_self _) h hc

end Model
