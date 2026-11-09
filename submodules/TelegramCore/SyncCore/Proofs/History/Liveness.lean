import Proofs.History.Live

/-!
History's liveness (M5 Task 4, plan decision 6): from every reachable world whose core runs, quiescent steps reach one
where every viewed chat has no hole (`history_synced_reachable`). The measure is the summed length of the viewed chats'
holes (`hV`), which no quiescent step raises. A chosen run first drains what is in flight without firing a timer (by
the timer inputs, then the machine's weight), and from that settled world fills a viewed chat's first hole: its want
starts it once its pause and backoff timers fire, and its commit closes the hole's top, so the measure drops.
-/

namespace Model

open SyncCore SyncCore.History

def WellHole (h : Nat × Nat) : Prop := 1 ≤ h.1 ∧ h.1 ≤ h.2 ∧ h.2 ≤ topId

/-- What liveness needs of the stores: holes are ranges inside `[1, topId]`, a store holds each id once, and so does a
page record. -/
structure HolesOk (w : HistoryWorld) : Prop where
  holes : ∀ p, ∀ h ∈ (w.store p).holes, WellHole h
  stored : ∀ p, (w.store p).stored.Nodup
  ids : ∀ r ∈ w.answered, r.ids.Nodup

theorem wellHole_subtract {holes : List (Nat × Nat)} (h : ∀ x ∈ holes, WellHole x) (a b : Nat) :
    ∀ x ∈ subtractRange holes a b, WellHole x := by
  intro x hx
  simp only [subtractRange, List.mem_flatMap] at hx
  obtain ⟨y, hy, hx⟩ := hx
  have := h y hy
  unfold WellHole at this ⊢
  split at hx
  · simp at hx; subst hx; exact this
  · rename_i hov
    simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hov
    simp only [List.mem_append] at hx
    rcases hx with hx | hx <;> split at hx <;> simp at hx <;> subst hx <;> simp <;> omega

theorem pageOf_sorted {S : List Nat} (hs : S.Pairwise (· < ·)) (d : Direction) (b : Bounds) :
    (pageOf S d b).Pairwise (· < ·) := by
  have hrev : ∀ (l : List Nat) (n : Nat), ((l.reverse.take n).reverse).Sublist l := fun l n => by
    have := (List.take_sublist n l.reverse).reverse
    simpa using this
  unfold pageOf
  split
  · split
    · exact hs.sublist ((List.take_sublist _ _).trans List.filter_sublist)
    · exact hs.sublist ((hrev _ _).trans List.filter_sublist)
  · rename_i anchor
    rw [List.pairwise_append]
    refine ⟨hs.sublist ((hrev _ _).trans List.filter_sublist),
      hs.sublist ((List.take_sublist _ _).trans List.filter_sublist), ?_⟩
    intro x hx y hy
    have hx' := (hrev _ _).subset hx
    have hy' := (List.take_sublist _ _).subset hy
    simp only [List.mem_filter, decide_eq_true_eq] at hx' hy'
    omega

theorem nodup_of_sorted {l : List Nat} (h : l.Pairwise (· < ·)) : l.Nodup := h.imp (fun h => Nat.ne_of_lt h)

/-- A store that is well formed. -/
def StoreOk (st : HStore) : Prop := (∀ h ∈ st.holes, WellHole h) ∧ st.stored.Nodup

theorem HolesOk.store {w : HistoryWorld} (h : HolesOk w) (p : Nat) : StoreOk (w.store p) := ⟨h.holes p, h.stored p⟩

theorem HolesOk.of {w' : HistoryWorld} (hs : ∀ p, StoreOk (w'.store p)) (ha : ∀ r ∈ w'.answered, r.ids.Nodup) :
    HolesOk w' := ⟨fun p => (hs p).1, fun p => (hs p).2, ha⟩

theorem storeOk_stale {st : HStore} (h : StoreOk st) {page : List Nat} (hp : page.Nodup) (ids : List Nat)
    (closed : Nat × Nat) : StoreOk (staleStore st page ids closed) := by
  refine ⟨wellHole_subtract h.1 _ _, ?_⟩
  simp only [staleStore]
  rw [List.nodup_append]
  refine ⟨h.2, hp.sublist List.filter_sublist, ?_⟩
  intro a ha b hb hab
  subst hab
  simp only [List.mem_filter] at hb
  simp [ha] at hb

theorem storeOk_validate {st : HStore} (h : StoreOk st) {page : List Nat} (hp : page.Nodup) (gone found : List Nat) :
    StoreOk (validateStore st page gone found) := by
  refine ⟨h.1, ?_⟩
  simp only [validateStore]
  rw [List.nodup_append]
  refine ⟨h.2.sublist List.filter_sublist, hp.sublist List.filter_sublist, ?_⟩
  intro a ha b hb hab
  subst hab
  simp only [List.mem_filter] at ha hb
  simp [ha.1] at hb

theorem storeOk_set {w : HistoryWorld} (h : HolesOk w) (p : Nat) {st : HStore} (hst : StoreOk st) (q : Nat) :
    StoreOk ((w.setStore p st).store q) := by
  rw [store_setStore]; split
  · exact hst
  · exact h.store q

theorem storeOk_commit {st : HStore} (h : StoreOk st) {page : List Nat} (hp : page.Nodup) (gone : List Nat) (ok : Bool)
    (closed : Nat × Nat) : StoreOk (commitStore st page gone ok closed) := by
  refine ⟨?_, ?_⟩
  · simp only [commitStore]
    split
    · exact wellHole_subtract h.1 _ _
    · exact h.1
  · simp only [commitStore]
    rw [List.nodup_append]
    refine ⟨h.2.sublist List.filter_sublist, hp.sublist List.filter_sublist, ?_⟩
    intro a ha b hb hab
    subst hab
    simp only [List.mem_filter] at ha hb
    simp [ha.1] at hb

theorem setRecord_ids {w : HistoryWorld} (h : ∀ r ∈ w.answered, r.ids.Nodup) {r' : PageRec} (hr : r'.ids.Nodup) :
    ∀ r ∈ (w.setRecord r').answered, r.ids.Nodup := by
  intro r hr'
  simp only [HistoryWorld.setRecord, List.mem_map] at hr'
  obtain ⟨q, hq, rfl⟩ := hr'
  split
  · exact hr
  · exact h q hq

theorem HolesOk.perform {w : HistoryWorld} (h : HolesOk w) (e : History.Effect Token) : HolesOk (w.performEffect e) := by
  cases e with
  | send => exact ⟨h.holes, h.stored, h.ids⟩
  | startTimer => exact ⟨h.holes, h.stored, h.ids⟩
  | cancel => exact ⟨h.holes, h.stored, h.ids⟩
  | readCandidates t entry closed ids content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨_, _, hc⟩ := Option.bind_eq_some_iff.mp hr
      exact ⟨h.holes, h.stored, setRecord_ids h.ids (h.ids r (record?_mem hc).1)⟩
    · exact ⟨h.holes, h.stored, h.ids⟩
  | confirm t entry batch content =>
    simp only [HistoryWorld.performEffect]
    split
    · rename_i r hr
      obtain ⟨_, _, hc⟩ := Option.bind_eq_some_iff.mp hr
      exact ⟨h.holes, h.stored, setRecord_ids h.ids (h.ids r (record?_mem hc).1)⟩
    · exact ⟨h.holes, h.stored, h.ids⟩
  | commit t plan =>
    simp only [HistoryWorld.performEffect]
    unfold HistoryWorld.commit
    split
    · exact ⟨h.holes, h.stored, h.ids⟩
    · rename_i r hr
      obtain ⟨_, _, hc⟩ := Option.bind_eq_some_iff.mp hr
      have hrm := (record?_mem hc).1
      dsimp only
      have hfa : ∀ q ∈ w.answered.filter (·.token != r.token), q.ids.Nodup := fun q hq =>
        h.ids q (List.mem_filter.mp hq).1
      split
      · split
        · exact ⟨h.holes, h.stored, hfa⟩
        · refine HolesOk.of (fun q => ?_) hfa
          exact storeOk_set h _ (storeOk_validate (h.store _) ((h.ids r hrm).sublist List.filter_sublist) _ _) q
      split
      · split
        · refine HolesOk.of (fun q => ?_) hfa
          exact storeOk_set h _ (storeOk_stale (h.store _) ((h.ids r hrm).sublist List.filter_sublist) _ _) q
        · exact ⟨h.holes, h.stored, hfa⟩
      · refine HolesOk.of (fun q => ?_) hfa
        exact storeOk_set h _ (storeOk_commit (h.store _) ((h.ids r hrm).sublist List.filter_sublist) _ _ _) q

/-- The too-long answer's hole is a range inside `[1, topId]`. -/
theorem tooLongHole_well {synced : Option Nat} {S : List Nat} {x : Nat × Nat} (hx : x ∈ (tooLongHole synced S).toList) :
    WellHole x := by
  unfold tooLongHole at hx
  simp only at hx
  split at hx
  · rename_i hle
    simp only [Option.toList_some, List.mem_singleton] at hx
    subst hx
    refine ⟨?_, hle, ?_⟩
    · cases synced <;> simp
    · cases listMax S <;> simp [Nat.min_le_right]
  · simp at hx

theorem HolesOk.next {w w' : HistoryWorld} (h : HolesOk w) (hi : HInv w) {c : HChoice} (hn : w.next c = some w') :
    HolesOk w' := by
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    exact (⟨h.holes, h.stored, h.ids⟩ : HolesOk { w with effects := w.effects.eraseIdx i }).perform e
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, entry, b, sent⟩, _, rfl⟩ := hn
    refine ⟨h.holes, h.stored, fun r hr => ?_⟩
    simp only [List.mem_append, List.mem_singleton] at hr
    rcases hr with hr | rfl
    · exact h.ids r hr
    · exact nodup_of_sorted (pageOf_sorted (hi.serverIds _).1 _ _)
  | fail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact ⟨h.holes, h.stored, h.ids⟩
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases hr : content.bind w.record? with
    | none => simp only [hr]; exact ⟨h.holes, h.stored, h.ids⟩
    | some r =>
      simp only [hr, Option.map_some, Option.getD_some]
      have hrm := (record?_mem (Option.bind_eq_some_iff.mp hr |>.choose_spec.2)).1
      exact ⟨h.holes, h.stored, setRecord_ids h.ids (h.ids r hrm)⟩
  | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact ⟨h.holes, h.stored, h.ids⟩
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      unfold HistoryWorld.feed; split <;> exact ⟨h.holes, h.stored, h.ids⟩
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact ⟨h.holes, h.stored, h.ids⟩
  | want peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; unfold HistoryWorld.feed; split <;> exact ⟨h.holes, h.stored, h.ids⟩
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    unfold HistoryWorld.feed; split <;> exact ⟨h.holes, h.stored, h.ids⟩
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; unfold HistoryWorld.feed; split <;> exact ⟨h.holes, h.stored, h.ids⟩
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    unfold HistoryWorld.feed; split <;> exact ⟨h.holes, h.stored, h.ids⟩
  | viewOn peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact ⟨h.holes, h.stored, h.ids⟩
  | viewOff peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact ⟨h.holes, h.stored, h.ids⟩
    · cases hn
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨c, _, rfl⟩ := hn
    refine HolesOk.of (fun q => ?_) h.ids
    show StoreOk ((w.setStore peer _).store q)
    refine storeOk_set h peer ?_ q
    refine ⟨(h.store peer).1, ?_⟩
    show ((w.store peer).stored ++ [w.nextId]).Nodup
    rw [List.nodup_append]
    refine ⟨h.stored peer, by simp, ?_⟩
    intro a ha b hb hab
    simp only [List.mem_singleton] at hb
    have := hi.storedFresh peer a ha; omega
  | delete peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
      refine HolesOk.of (fun q => ?_) h.ids
      show StoreOk ((w.setStore peer _).store q)
      refine storeOk_set h peer ?_ q
      exact ⟨(h.store peer).1, (h.stored peer).sublist List.filter_sublist⟩
    · cases hn
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · rename_i hcond
      cases hn
      simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
      refine HolesOk.of (fun q => ?_) h.ids
      show StoreOk ((w.setStore peer _).store q)
      refine storeOk_set h peer ?_ q
      refine ⟨?_, h.stored peer⟩
      intro x hx
      simp only [List.mem_append, List.mem_singleton] at hx
      rcases hx with hx | rfl
      · exact (h.store peer).1 x hx
      · unfold WellHole; omega
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn
      refine HolesOk.of (fun q => ?_) h.ids
      show StoreOk ((w.setStore peer _).store q)
      refine storeOk_set h peer ?_ q
      exact ⟨(h.store peer).1, h.stored peer⟩
    · cases hn
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · rename_i hcond
      cases hn
      simp only [Bool.and_eq_true, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at hcond
      refine HolesOk.of (fun q => ?_) h.ids
      show StoreOk ((w.setStore peer _).store q)
      refine storeOk_set h peer ?_ q
      refine ⟨(h.store peer).1, ?_⟩
      show ((w.store peer).stored ++ [id]).Nodup
      rw [List.nodup_append]
      refine ⟨h.stored peer, by simp, ?_⟩
      intro a ha b hb hab
      simp only [List.mem_singleton] at hb
      subst hb; subst hab; exact hcond.2 ha
    · cases hn
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, hc, hn⟩ := hn
    split at hn
    · cases hn
      refine HolesOk.of (fun q => ?_) h.ids
      show StoreOk ((w.setStore peer _).store q)
      refine storeOk_set h peer ⟨?_, ?_⟩ q
      · intro x hx
        simp only [tooLongStore, List.mem_append] at hx
        rcases hx with hx | hx
        · exact (h.store peer).1 x hx
        · exact tooLongHole_well hx
      · show ((w.store peer).stored ++ _).Nodup
        rw [List.nodup_append]
        have hsorted := (hi.sorted c (chat?_mem hc).1).filter (fun x => !drop.contains x)
        refine ⟨h.stored peer, ((List.pairwise_reverse.mpr (hsorted.imp fun hab => (Nat.ne_of_lt hab).symm) : List.Nodup _).sublist (List.take_sublist _ _)).filter _, ?_⟩
        intro a ha b hb hab
        subst hab
        simp only [List.mem_filter, Bool.not_eq_true', List.contains_eq_mem, decide_eq_false_iff_not] at hb
        exact hb.2 ha
    · cases hn

theorem holesOk_always {w : HistoryWorld} (h : HReachable w) : HolesOk w := by
  induction h with
  | initial chats nextId _ _ _ =>
    refine ⟨fun p x hx => ?_, fun p => by simp [HistoryWorld.store], fun r hr => by simp at hr⟩
    simp [HistoryWorld.store] at hx; subst hx; unfold WellHole; decide
  | step hr hs ih => exact ih.next (hInv_always hr).1 hs
  | kill _ ih => exact ⟨ih.holes, ih.stored, fun r hr => by simp [HistoryWorld.killed] at hr⟩
  | launch _ _ ih => exact ⟨ih.holes, ih.stored, ih.ids⟩

/-! ### The measure: the viewed chats' hole lengths -/

def holeLen (holes : List (Nat × Nat)) : Nat := (holes.map fun h => h.2 + 1 - h.1).sum

def hV (w : HistoryWorld) : Nat := (w.viewing.map fun p => holeLen (w.store p).holes).sum

theorem holeLen_flatMap (g : Nat × Nat → List (Nat × Nat)) :
    ∀ l : List (Nat × Nat), holeLen (l.flatMap g) = (l.map fun h => holeLen (g h)).sum
  | [] => rfl
  | x :: rest => by
    simp only [List.flatMap_cons, List.map_cons, List.sum_cons]
    rw [← holeLen_flatMap g rest]
    simp [holeLen, List.map_append, List.sum_append]

/-- One hole's pieces after a range is closed: never longer, and shorter when the range meets it. -/
theorem piece_len (h : Nat × Nat) (hw : h.1 ≤ h.2) (a b : Nat) (hab : a ≤ b) :
    holeLen (if h.2 < a || b < h.1 then [h]
      else (if h.1 < a then [(h.1, a - 1)] else []) ++ (if b < h.2 then [(b + 1, h.2)] else [])) ≤ h.2 + 1 - h.1 ∧
    (∀ i, h.1 ≤ i → i ≤ h.2 → a ≤ i → i ≤ b →
      holeLen (if h.2 < a || b < h.1 then [h]
        else (if h.1 < a then [(h.1, a - 1)] else []) ++ (if b < h.2 then [(b + 1, h.2)] else [])) < h.2 + 1 - h.1) := by
  constructor
  · split
    · simp [holeLen]
    · rename_i hov
      simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hov
      split <;> split <;> simp [holeLen] <;> omega
  · intro i h1 h2 h3 h4
    split
    · rename_i hov
      simp only [Bool.or_eq_true, decide_eq_true_eq] at hov
      omega
    · rename_i hov
      simp only [Bool.or_eq_true, decide_eq_true_eq, not_or, Nat.not_lt] at hov
      split <;> split <;> simp [holeLen] <;> omega

theorem subtract_len_le {holes : List (Nat × Nat)} (hw : ∀ h ∈ holes, h.1 ≤ h.2) {a b : Nat} (hab : a ≤ b) :
    holeLen (subtractRange holes a b) ≤ holeLen holes := by
  unfold subtractRange
  rw [holeLen_flatMap]
  exact sum_le_map holes _ _ (fun h hm => (piece_len h (hw h hm) a b hab).1)

theorem subtract_len_lt {holes : List (Nat × Nat)} (hw : ∀ h ∈ holes, h.1 ≤ h.2) {a b : Nat} (hab : a ≤ b)
    {h : Nat × Nat} (hm : h ∈ holes) {i : Nat} (h1 : h.1 ≤ i) (h2 : i ≤ h.2) (h3 : a ≤ i) (h4 : i ≤ b) :
    holeLen (subtractRange holes a b) < holeLen holes := by
  unfold subtractRange
  rw [holeLen_flatMap]
  have := sum_le_sub holes _ _ 1 (fun h hm => (piece_len h (hw h hm) a b hab).1) h hm
    (by have := (piece_len h (hw h hm) a b hab).2 i h1 h2 h3 h4; omega)
  unfold holeLen at this ⊢
  omega

/-- No step but a gap lengthens a hole. -/
def HolesLe (w w' : HistoryWorld) : Prop := ∀ p, holeLen (w'.store p).holes ≤ holeLen (w.store p).holes

theorem holesLe_commit {w : HistoryWorld} (h : HolesOk w) (t : Token) (plan : Plan Token) :
    HolesLe w (w.commit t plan) := by
  intro q
  unfold HistoryWorld.commit
  split
  · exact Nat.le_refl _
  · dsimp only
    split
    · split
      · exact Nat.le_refl _
      · show holeLen ((w.setStore _ _).store q).holes ≤ _
        rw [store_setStore]
        split
        · rename_i hq
          subst hq
          exact Nat.le_refl _
        · exact Nat.le_refl _
    split
    · split
      · rename_i r _ _ _ hok
        show holeLen ((w.setStore _ _).store q).holes ≤ _
        rw [store_setStore]
        split
        · rename_i hq
          subst hq
          simp only [staleStore]
          have hle : plan.closed.1 ≤ plan.closed.2 := by
            simp only [HistoryWorld.staleCloseOk, Bool.and_eq_true, decide_eq_true_eq] at hok
            exact hok.1.2
          exact subtract_len_le (fun x hx => ((h.holes _ x hx)).2.1) hle
        · exact Nat.le_refl _
      · exact Nat.le_refl _
    · rename_i r _ _ _
      show holeLen ((w.setStore _ _).store q).holes ≤ _
      rw [store_setStore]
      split
      · rename_i hq
        subst hq
        simp only [commitStore]
        split
        · rename_i hok
          have hle : plan.closed.1 ≤ plan.closed.2 := by
            simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq] at hok
            exact hok.2
          exact subtract_len_le (fun x hx => ((h.holes _ x hx)).2.1) hle
        · exact Nat.le_refl _
      · exact Nat.le_refl _

theorem holesLe_perform {w : HistoryWorld} (h : HolesOk w) (e : History.Effect Token) :
    HolesLe w (w.performEffect e) := by
  cases e with
  | commit t plan => exact holesLe_commit h t plan
  | readCandidates t entry closed ids content =>
    obtain ⟨an, cs, _, heq⟩ := readCandidates_shape w t entry closed ids content
    rw [heq]; intro q; exact Nat.le_refl _
  | confirm t entry batch content =>
    obtain ⟨an, _, heq⟩ := confirm_shape w t entry batch content
    rw [heq]; intro q; exact Nat.le_refl _
  | send => intro q; exact Nat.le_refl _
  | startTimer => intro q; exact Nat.le_refl _
  | cancel => intro q; exact Nat.le_refl _

theorem feed_stores (w : HistoryWorld) (x : History.Input Token) : (w.feed x).stores = w.stores ∧
    (w.feed x).viewing = w.viewing := by
  unfold HistoryWorld.feed; split <;> exact ⟨rfl, rfl⟩

theorem store_of_stores {w w' : HistoryWorld} (h : w'.stores = w.stores) (p : Nat) : w'.store p = w.store p := by
  simp [HistoryWorld.store, h]

/-- A quiescent step keeps the views and lengthens no hole. -/
theorem quiescent_holes {w w' : HistoryWorld} (h : HolesOk w) {c : HChoice} (hq : c.quiescent = true)
    (hn : w.next c = some w') : HolesLe w w' ∧ w'.viewing = w.viewing := by
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    refine ⟨holesLe_perform (w := { w with effects := w.effects.eraseIdx i }) ⟨h.holes, h.stored, h.ids⟩ e, ?_⟩
    cases e with
    | commit t plan => obtain ⟨_, _, _, _, heq⟩ := commit_shape { w with effects := w.effects.eraseIdx i } t plan
                       simp only [HistoryWorld.performEffect]; rw [heq]
    | readCandidates t entry closed ids content =>
      obtain ⟨_, _, _, heq⟩ := readCandidates_shape { w with effects := w.effects.eraseIdx i } t entry closed ids content
      rw [heq]
    | confirm t entry batch content =>
      obtain ⟨_, _, heq⟩ := confirm_shape { w with effects := w.effects.eraseIdx i } t entry batch content
      rw [heq]
    | send => rfl
    | startTimer => rfl
    | cancel => rfl
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact ⟨fun q => Nat.le_refl _, rfl⟩
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases content.bind w.record? <;> exact ⟨fun q => Nat.le_refl _, rfl⟩
  | deliver i =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.map_eq_some_iff] at hn
      obtain ⟨x, _, rfl⟩ := hn
      have := feed_stores { w with inbox := w.inbox.eraseIdx i } x
      exact ⟨fun q => by rw [store_of_stores this.1]; exact Nat.le_refl _, this.2⟩
    · cases hn
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact ⟨fun q => Nat.le_refl _, rfl⟩
  | want peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn
        have := feed_stores w (.wanted .view e)
        exact ⟨fun q => by rw [store_of_stores this.1]; exact Nat.le_refl _, this.2⟩
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    have := feed_stores w (.unwanted .view e)
    exact ⟨fun q => by rw [store_of_stores this.1]; exact Nat.le_refl _, this.2⟩
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn
        have := feed_stores w (.wanted .validation e)
        exact ⟨fun q => by rw [store_of_stores this.1]; exact Nat.le_refl _, this.2⟩
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    have := feed_stores w (.unwanted .validation e)
    exact ⟨fun q => by rw [store_of_stores this.1]; exact Nat.le_refl _, this.2⟩
  | fail => simp [HChoice.quiescent] at hq
  | confirmFail => simp [HChoice.quiescent] at hq
  | viewOn => simp [HChoice.quiescent] at hq
  | viewOff => simp [HChoice.quiescent] at hq
  | newMessage => simp [HChoice.quiescent] at hq
  | delete => simp [HChoice.quiescent] at hq
  | gap => simp [HChoice.quiescent] at hq
  | missed => simp [HChoice.quiescent] at hq
  | foreignWrite => simp [HChoice.quiescent] at hq
  | tooLong => simp [HChoice.quiescent] at hq

theorem hV_le {w w' : HistoryWorld} (h : HolesLe w w') (hv : w'.viewing = w.viewing) : hV w' ≤ hV w := by
  unfold hV; rw [hv]; exact sum_le_map _ _ _ (fun p _ => h p)

/-! ### Quiescent runs -/

inductive HQRun : HistoryWorld → HistoryWorld → Prop
  | refl (w : HistoryWorld) : HQRun w w
  | step {w w₁ w₂ : HistoryWorld} {c : HChoice} : c.quiescent = true → w.next c = some w₁ → HQRun w₁ w₂ → HQRun w w₂

theorem HQRun.trans {a b c : HistoryWorld} (r1 : HQRun a b) (r2 : HQRun b c) : HQRun a c := by
  induction r1 with
  | refl => exact r2
  | step hq hn _ ih => exact .step hq hn (ih r2)

theorem HQRun.single {w w' : HistoryWorld} {c : HChoice} (hq : c.quiescent = true) (hn : w.next c = some w') :
    HQRun w w' := .step hq hn (.refl _)

theorem HQRun.reachable {w w' : HistoryWorld} (r : HQRun w w') (h : HReachable w) : HReachable w' := by
  induction r with
  | refl => exact h
  | step _ hn _ ih => exact ih (.step h hn)

theorem HQRun.measure {w w' : HistoryWorld} (r : HQRun w w') (h : HReachable w) :
    hV w' ≤ hV w ∧ w'.viewing = w.viewing := by
  induction r with
  | refl => exact ⟨Nat.le_refl _, rfl⟩
  | step hq hn _ ih =>
    have h1 := quiescent_holes (holesOk_always h) hq hn
    have h2 := ih (.step h hn)
    exact ⟨Nat.le_trans h2.1 (hV_le h1.1 h1.2), h2.2.trans h1.2⟩

/-! ### The drain -/

def isTimer : History.Input Token → Bool
  | .timerFired _ => true
  | _ => false

def tfCount (w : HistoryWorld) : Nat := (w.inbox.filter isTimer).length

def fbCount (l : List (History.Input Token)) : Nat := (l.filter fedBack).length

def drainW (w : HistoryWorld) : Nat :=
  match w.core with
  | some s => hmW s + hEffSum w.effects + 2 * w.requests.length + 2 * w.confirms.length + fbCount w.inbox
  | none => 0

def stale (w : HistoryWorld) (e : Entry) : Bool :=
  !(w.viewing.contains e.key.peer && w.firstHole e.key.peer == some e)

/-- Nothing in flight but timers, and every want a viewed chat's first hole. -/
def Settled (w : HistoryWorld) : Prop :=
  w.effects = [] ∧ w.requests = [] ∧ w.confirms = [] ∧ w.inbox = [] ∧ w.wanted.find? (stale w) = none

def DrainLt (w' w : HistoryWorld) : Prop :=
  tfCount w' < tfCount w ∨ (tfCount w' ≤ tfCount w ∧ drainW w' < drainW w)

theorem fbCount_append (a b : List (History.Input Token)) : fbCount (a ++ b) = fbCount a + fbCount b := by
  simp [fbCount, List.filter_append]

theorem tfCount_le_filter (w : HistoryWorld) (p : History.Input Token → Bool) (hp : ∀ x, isTimer x = true → p x = true) :
    ((w.inbox.filter p).filter isTimer).length = tfCount w := by
  unfold tfCount
  rw [List.filter_filter]
  congr 1
  apply List.filter_congr
  intro x _
  cases h : isTimer x <;> simp [h, hp x]

theorem wanted_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry} (he : e ∈ w.wanted) :
    (Source.view, e) ∈ s.wanted := by
  simp only [HistoryWorld.wanted, hc, Option.map_some, Option.getD_some, List.mem_filterMap] at he
  obtain ⟨⟨src, e'⟩, hm, hx⟩ := he
  split at hx
  · rename_i hs; simp at hs hx; subst hs; subst hx; exact hm
  · cases hx

theorem drain_unwant {w : HistoryWorld} {s : HState} (hc : w.core = some s) (m : HMOn w s) {e : Entry}
    (he : e ∈ w.wanted) : DrainLt (w.feed (.unwanted .view e)) w := by
  right
  rw [feed_some w _ hc]
  have := unwanted_weight s .view e m.facts (wanted_mem hc he)
  refine ⟨Nat.le_refl _, ?_⟩
  simp only [drainW, hc, State.step, hEffSum, List.map_append, List.sum_append] at this ⊢
  omega

/-- The inbox a cancel keeps. -/
def cancelKeep (t : Token) : History.Input Token → Bool
  | .answered t' _ | .candidates t' _ | .confirmed t' _ | .confirmFailed t' _ => t' != t
  | _ => true

theorem drain_perform {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : History.Effect Token}
    {rest : List (History.Effect Token)} (he : w.effects = e :: rest) :
    DrainLt ({ w with effects := w.effects.eraseIdx 0 }.performEffect e) w := by
  right
  have hw : w.effects.eraseIdx 0 = rest := by rw [he]; rfl
  rw [hw]
  cases e with
  | send t entry b =>
    simp only [HistoryWorld.performEffect, drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons,
      List.length_append, List.length_singleton]
    omega
  | startTimer t ms =>
    simp only [HistoryWorld.performEffect, drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons]
    omega
  | cancel t =>
    have hW : { w with effects := rest }.performEffect (.cancel t) =
        { w with effects := rest, requests := w.requests.filter (·.1 != t),
                 confirms := w.confirms.filter (·.1 != t), inbox := w.inbox.filter (cancelKeep t) } := rfl
    rw [hW]
    simp only [drainW, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons]
    refine ⟨Nat.le_of_eq (tfCount_le_filter w _ (fun x hx => by cases x <;> simp_all [isTimer, cancelKeep])), ?_⟩
    have h1 := List.length_filter_le (fun q : Token × Entry × Bounds × Nat => q.1 != t) w.requests
    have h2 := List.length_filter_le (fun q : Token × Option Token × Nat × List Nat => q.1 != t) w.confirms
    have h3 : fbCount (w.inbox.filter (cancelKeep t)) ≤ fbCount w.inbox := by
      unfold fbCount; rw [List.filter_filter]
      exact filter_length_le _ _ _ (fun x _ hx => by simp only [Bool.and_eq_true] at hx; exact hx.1)
    omega
  | readCandidates t entry closed ids content =>
    obtain ⟨an, cs, _, heq⟩ := readCandidates_shape { w with effects := rest } t entry closed ids content
    rw [heq]
    simp only [drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons, fbCount_append]
    refine ⟨by simp [List.filter_append, isTimer], ?_⟩
    simp only [fbCount, List.filter_cons, List.filter_nil, fedBack, ite_true, List.length_cons, List.length_nil]
    omega
  | confirm t entry batch content =>
    obtain ⟨an, _, heq⟩ := confirm_shape { w with effects := rest } t entry batch content
    rw [heq]
    simp only [drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons, List.length_append,
      List.length_singleton]
    omega
  | commit t plan =>
    obtain ⟨st, an, r, _, heq⟩ := commit_shape { w with effects := rest } t plan
    simp only [HistoryWorld.performEffect]
    rw [heq]
    simp only [drainW, tfCount, hc, he, hEffSum, hEffW, List.map_cons, List.sum_cons, fbCount_append]
    refine ⟨by simp [List.filter_append, isTimer], ?_⟩
    simp only [fbCount, List.filter_cons, List.filter_nil, fedBack, ite_true, List.length_cons, List.length_nil]
    omega

theorem next_core {w w' : HistoryWorld} {c : HChoice} (hn : w.next c = some w') (hc : w.core.isSome = true) :
    w'.core.isSome = true := by
  have hfeed : ∀ (v : HistoryWorld) (x : History.Input Token), v.core.isSome = true → (v.feed x).core.isSome = true :=
    fun v x hv => by
      obtain ⟨s, hs⟩ := Option.isSome_iff_exists.mp hv
      rw [feed_some v x hs]; rfl
  cases c with
  | perform i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨e, _, rfl⟩ := hn
    rw [(perform_facts _ e).core]; exact hc
  | answer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact hc
  | fail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact hc
  | confirmAnswer i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨⟨token, content, peer, batch⟩, _, rfl⟩ := hn
    dsimp only
    cases content.bind w.record? <;> exact hc
  | confirmFail i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact hc
  | deliver i =>
    simp only [HistoryWorld.next, hc, ite_true, Option.map_eq_some_iff] at hn
    obtain ⟨x, _, rfl⟩ := hn
    exact hfeed _ x hc
  | fire i =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact hc
  | want peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact hfeed _ _ hc
    · cases hn
  | unwant =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact hfeed _ _ hc
  | validate peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · simp only [Option.bind_eq_some_iff] at hn
      obtain ⟨e, _, hn⟩ := hn
      split at hn
      · cases hn
      · cases hn; exact hfeed _ _ hc
    · cases hn
  | unvalidate =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn
    exact hfeed _ _ hc
  | viewOn peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn
    · cases hn; exact hc
  | viewOff peer =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | newMessage peer =>
    simp only [HistoryWorld.next, Option.map_eq_some_iff] at hn
    obtain ⟨_, _, rfl⟩ := hn; exact hc
  | delete peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | gap peer lo hi' drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | missed peer =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | foreignWrite peer id =>
    simp only [HistoryWorld.next] at hn
    split at hn
    · cases hn; exact hc
    · cases hn
  | tooLong peer drop =>
    simp only [HistoryWorld.next, Option.bind_eq_some_iff] at hn
    obtain ⟨c, _, hn⟩ := hn
    split at hn
    · cases hn; exact hc
    · cases hn

/-- One step of the drain, whichever comes first: a stale want withdrawn, the first effect performed, the first request
answered, the first confirmation answered, the first input delivered. -/
theorem hDrain_step {w : HistoryWorld} (h : HReachable w) {s : HState} (hc : w.core = some s) (hns : ¬ Settled w) :
    ∃ c w', c.quiescent = true ∧ w.next c = some w' ∧ DrainLt w' w := by
  have m := (hmInv_always h).on s hc
  cases hf : w.wanted.find? (stale w) with
  | some e =>
    refine ⟨.unwant, _, rfl, ?_, drain_unwant hc m (List.mem_of_find?_eq_some hf)⟩
    show (w.wanted.find? (stale w)).map _ = _
    rw [hf]; rfl
  | none =>
    cases he : w.effects with
    | cons e rest =>
      refine ⟨.perform 0, _, rfl, ?_, drain_perform hc he⟩
      simp [HistoryWorld.next, he]
    | nil =>
    cases hr : w.requests with
    | cons q rest =>
      obtain ⟨t, entry, b, g⟩ := q
      refine ⟨.answer 0, _, rfl, by simp [HistoryWorld.next, hr]; rfl, Or.inr ⟨?_, ?_⟩⟩
      · simp [tfCount, List.filter_append, isTimer]
      · simp only [drainW, hc, hr, List.eraseIdx_cons_zero, List.length_cons, fbCount_append]
        simp only [fbCount, List.filter_cons, List.filter_nil, fedBack, ite_true, List.length_cons, List.length_nil]
        omega
    | nil =>
    cases hcf : w.confirms with
    | cons q rest =>
      obtain ⟨t, content, peer, batch⟩ := q
      have hW : ∃ an g, w.next (.confirmAnswer 0) = some { w with answered := an, confirms := rest, inbox := w.inbox ++ [.confirmed t g] } := by
        simp only [HistoryWorld.next, hcf, List.getElem?_cons_zero, Option.map_some, Option.some.injEq,
          List.eraseIdx_cons_zero]
        cases content.bind w.record? with
        | none => exact ⟨w.answered, _, rfl⟩
        | some r => exact ⟨_, _, rfl⟩
      obtain ⟨an, g, hW⟩ := hW
      refine ⟨.confirmAnswer 0, _, rfl, hW, Or.inr ⟨?_, ?_⟩⟩
      · simp [tfCount, List.filter_append, isTimer]
      · simp only [drainW, hc, hcf, List.length_cons, fbCount_append]
        simp only [fbCount, List.filter_cons, List.filter_nil, fedBack, ite_true, List.length_cons, List.length_nil]
        omega
    | nil =>
    cases hi : w.inbox with
    | cons x rest =>
      have hn : w.next (.deliver 0) = some ({ w with inbox := rest }.feed x) := by
        simp only [HistoryWorld.next, hc, Option.isSome_some, ite_true, hi, List.getElem?_cons_zero, Option.map_some,
          List.eraseIdx_cons_zero]
      refine ⟨.deliver 0, _, rfl, hn, ?_⟩
      rw [feed_some _ x (by exact hc)]
      cases hx : isTimer x
      · -- a fed-back input: the machine's weight drops below the input's own
        have hk := m.kinds x (by rw [hi]; exact List.mem_cons_self ..)
        have hfb : fedBack x = true := by cases x <;> simp_all [inItem, isTimer, fedBack]
        have hw := row_weight s x m.facts hfb
        right
        refine ⟨by simp [tfCount, hi, hx], ?_⟩
        simp only [drainW, hc, hi, hEffSum, List.map_append, List.sum_append, List.eraseIdx_cons_zero] at hw ⊢
        simp only [fbCount, List.filter_cons, hfb, ite_true, List.length_cons]
        omega
      · left
        simp [tfCount, hi, hx]
    | nil =>
    exact absurd ⟨he, hr, hcf, hi, hf⟩ hns

/-- The drain: from a reachable world whose core runs, quiescent steps reach a settled one. -/
theorem hDrain : ∀ (a : Nat) (w : HistoryWorld), tfCount w < a → ∀ (b : Nat), drainW w < b → HReachable w →
    w.core.isSome = true → ∃ w', HQRun w w' ∧ Settled w' ∧ w'.core.isSome = true
  | 0, _, ha, _, _, _, _ => absurd ha (Nat.not_lt_zero _)
  | a + 1, w, ha, 0, hb, _, _ => absurd hb (Nat.not_lt_zero _)
  | a + 1, w, ha, b + 1, hb, h, hc => by
    by_cases hs : Settled w
    · exact ⟨w, .refl w, hs, hc⟩
    · obtain ⟨s, hcs⟩ := Option.isSome_iff_exists.mp hc
      obtain ⟨c, w', hq, hn, hlt⟩ := hDrain_step h hcs hs
      have h' := HReachable.step h hn
      have hc' := next_core hn hc
      rcases hlt with hlt | ⟨hle, hlt⟩
      · obtain ⟨w'', r, hs'', hc''⟩ := hDrain a w' (by omega) (drainW w' + 1) (by omega) h' hc'
        exact ⟨w'', .step hq hn r, hs'', hc''⟩
      · obtain ⟨w'', r, hs'', hc''⟩ := hDrain (a + 1) w' (by omega) b (by omega) h' hc'
        exact ⟨w'', .step hq hn r, hs'', hc''⟩

/-! ### From a settled world: the first hole's fill -/

theorem settled_running {w : HistoryWorld} {s : HState} (m : HMOn w s) (hs : Settled w) : s.running = [] := by
  obtain ⟨he, hr, hcf, hi, _⟩ := hs
  cases hrun : s.running with
  | nil => rfl
  | cons f rest =>
    have := m.ev_run f (by rw [hrun]; exact List.mem_cons_self ..)
    rw [mem_items, he, hr, hcf, hi] at this
    simp only [List.not_mem_nil, false_and, exists_false, false_or] at this
    obtain ⟨t, _, ht⟩ := this
    have := congrArg Prod.snd ht
    simp only at this
    unfold stageKind at this
    split at this <;> omega

theorem settled_timer {w : HistoryWorld} (hs : Settled w) {n : Nat} (h : (n, 4) ∈ items w) :
    ∃ t ∈ w.timers, t.n = n := by
  obtain ⟨he, hr, hcf, hi, _⟩ := hs
  rw [mem_items, he, hr, hcf, hi] at h
  simp only [List.not_mem_nil, false_and, exists_false, false_or, Prod.mk.injEq] at h
  obtain ⟨t, ht, h1, _⟩ := h
  exact ⟨t, ht, h1⟩

/-- The view's entry for a chat's hole topped at `h2`. -/
def holeEntry (p h2 : Nat) (rc : Bool) : Entry :=
  { key := { peer := p, thread := none, space := 0 }, direction := .range h2 1, count := hCount,
    shape := { reconciles := rc } }

theorem foldl_mem_gen {α : Type} (f : Option α → α → Option α) (hf : ∀ b y, f b y = some y ∨ f b y = b) :
    ∀ (l : List α) (b : Option α) {x : α}, l.foldl f b = some x → x ∈ l ∨ b = some x
  | [], b, x, h => Or.inr h
  | y :: rest, b, x, h => by
    simp only [List.foldl_cons] at h
    rcases foldl_mem_gen f hf rest _ h with h' | h'
    · exact Or.inl (List.mem_cons_of_mem _ h')
    · rcases hf b y with h2 | h2
      · rw [h2] at h'; cases h'; exact Or.inl List.mem_cons_self
      · rw [h2] at h'; exact Or.inr h'

theorem foldl_some_gen {α : Type} (f : Option α → α → Option α) (hf : ∀ b y, (f b y).isSome = true) :
    ∀ (l : List α) (b : Option α), l ≠ [] → (l.foldl f b).isSome = true
  | [], _, h => absurd rfl h
  | y :: rest, b, _ => by
    simp only [List.foldl_cons]
    cases rest with
    | nil => exact hf b y
    | cons z rest' => exact foldl_some_gen f hf (z :: rest') _ (by simp)

/-- A chat with a hole has a first hole: its entry asks from one of its holes' top. -/
theorem firstHole_spec {w : HistoryWorld} {p : Nat} (hh : (w.store p).holes ≠ []) :
    ∃ x ∈ (w.store p).holes, w.firstHole p = some (holeEntry p x.2 (w.reconciles p)) := by
  unfold HistoryWorld.firstHole
  simp only
  split
  · rename_i x heq
    refine ⟨x, ?_, rfl⟩
    rcases foldl_mem_gen _ (fun b y => by
        cases b with
        | none => exact Or.inl rfl
        | some z => by_cases hz : z.2 < y.2 <;> simp [hz]) _ _ heq with hm | hm
    · exact hm
    · cases hm
  · rename_i heq
    revert heq
    refine fun heq => ?_
    have key : ∀ {α : Type} (f : Option α → α → Option α) (l : List α), (∀ b y, (f b y).isSome = true) → l ≠ [] →
        l.foldl f none ≠ none := fun f l hf hl h => by
      have := foldl_some_gen f hf l none hl; rw [h] at this; cases this
    exact (key _ _ (fun b y => by
      cases b with
      | none => rfl
      | some z => by_cases hz : z.2 < y.2 <;> simp [hz]) hh heq).elim

theorem startAll_idle_none : ∀ (n : Nat) (s : HState), s.next = none → s.startAll n = Stepped.none s
  | 0, s, _ => rfl
  | n + 1, s, h => by
    simp only [State.startAll]
    have : s.startOne = none := by simp [State.startOne, h]
    rw [this]

/-- `start` when only `e`'s wants could start: it starts one of them, or nothing if none is ready. -/
theorem start_only {s : HState} {e : Entry} (hready : ∀ x ∈ s.wanted, s.ready x.1 x.2 = true → x.2 = e) :
    (∃ src, s.start = ⟨startedState s src e, #[.send s.token e (bounds e.direction e.count)]⟩) ∨
      s.start = Stepped.none s := by
  cases hn : s.next with
  | none => right; exact startAll_idle_none _ s hn
  | some x =>
    left
    obtain ⟨hxm, hxr⟩ := next_mem hn
    have hxe := hready x hxm hxr
    obtain ⟨src, e'⟩ := x
    simp only at hxe; subst hxe
    refine ⟨src, ?_⟩
    have hlen : s.wanted.length = (s.wanted.length - 1) + 1 := by
      have := List.length_pos_of_mem hxm; omega
    unfold State.start
    rw [hlen]
    simp only [State.startAll]
    have h1 : s.startOne = some ⟨startedState s src e', #[.send s.token e' (bounds e'.direction e'.count)]⟩ := by
      simp [State.startOne, hn, startedState]
    rw [h1]
    have hidle : (startedState s src e').next = none := by
      rw [next_none_iff]
      unfold readyCount
      rw [List.length_eq_zero_iff, List.filter_eq_nil_iff]
      intro y hy hry
      have hr := ready_started hry
      have := hready y hy hr
      rw [← this] at hry
      rw [not_ready_started] at hry
      cases hry
    show Stepped.andThen _ _ = _
    simp only [Stepped.andThen]
    rw [startAll_idle_none _ _ hidle]
    simp [Stepped.none]

theorem not_ready_of_idle {s : HState} (h : s.next = none) {x : Source × Entry} (hx : x ∈ s.wanted) :
    s.ready x.1 x.2 = false := by
  rw [next_none_iff] at h
  unfold readyCount at h
  rw [List.length_eq_zero_iff, List.filter_eq_nil_iff] at h
  cases hr : s.ready x.1 x.2
  · rfl
  · exact absurd hr (h x hx)

theorem ready_of_free {s : HState} (hr : s.running = []) {e : Entry} (hp : s.isPaused e = false)
    (hb : s.backingOff e = false) (src : Source) : s.ready src e = true := by
  simp [State.ready, State.busy, State.preloading, hr, hp, hb, preloadSlots]

theorem eq_of_nodup_filterMap {α β : Type} (g : α → Option β) : ∀ {l : List α}, (l.filterMap g).Nodup →
    ∀ {x y : α} {v : β}, x ∈ l → y ∈ l → g x = some v → g y = some v → x = y
  | [], _, _, _, _, hx, _, _, _ => by simp at hx
  | z :: rest, h, x, y, v, hx, hy, hgx, hgy => by
    simp only [List.filterMap_cons] at h
    have hrest : (rest.filterMap g).Nodup := by
      split at h
      · exact h
      · exact (List.nodup_cons.mp h).2
    rcases List.mem_cons.mp hx with h1 | h1
    · rcases List.mem_cons.mp hy with h2 | h2
      · rw [h1, h2]
      · subst h1; rw [hgx] at h
        exact absurd (List.mem_filterMap.mpr ⟨y, h2, hgy⟩) (List.nodup_cons.mp h).1
    · rcases List.mem_cons.mp hy with h2 | h2
      · subst h2; rw [hgy] at h
        exact absurd (List.mem_filterMap.mpr ⟨x, h1, hgx⟩) (List.nodup_cons.mp h).1
      · exact eq_of_nodup_filterMap g hrest h1 h2 hgx hgy

theorem paused_tok_unique {s : HState} (hm : MFacts s) {q q' : Entry × Token} (hq : q ∈ s.paused)
    (hq' : q' ∈ s.paused) (h : q.2 = q'.2) : q = q' := by
  have hn : (s.paused.map (·.2.n)).Nodup :=
    hm.nodup.sublist ((List.sublist_append_right _ _).trans (List.sublist_append_left _ _))
  exact eq_of_nodup_map (·.2.n) hn hq hq' (by simp [h])

theorem paused_entry_unique {s : HState} (hm : MFacts s) {q q' : Entry × Token} (hq : q ∈ s.paused)
    (hq' : q' ∈ s.paused) (h : q.1 = q'.1) : q = q' := eq_of_nodup_map (·.1) hm.pausedOnce hq hq' h

theorem waiting_tok_unique {s : HState} (hm : MFacts s) {y y' : Waiting} {t : Token} (hy : y ∈ s.waiting)
    (hy' : y' ∈ s.waiting) (h : y.timer = some t) (h' : y'.timer = some t) : y = y' := by
  have hn : (s.waiting.filterMap (·.timer.map (·.n))).Nodup := hm.nodup.sublist (List.sublist_append_right _ _)
  exact eq_of_nodup_filterMap _ hn (v := t.n) hy hy' (by simp [h]) (by simp [h'])

theorem waiting_entry_unique {s : HState} (hm : MFacts s) {y y' : Waiting} (hy : y ∈ s.waiting)
    (hy' : y' ∈ s.waiting) (h : y.entry = y'.entry) : y = y' := eq_of_nodup_map (·.entry) hm.waitingOnce hy hy' h

theorem timer_index {w : HistoryWorld} {t : Token} (h : t ∈ w.timers) : ∃ j : Nat, w.timers[j]? = some t :=
  List.mem_iff_getElem?.mp h

/-- What the fill of the first hole leaves alone: the stores, the views and the chats. -/
structure Same (w0 w : HistoryWorld) : Prop where
  stores : w.stores = w0.stores
  viewing : w.viewing = w0.viewing
  chats : w.chats = w0.chats

theorem Same.trans {a b c : HistoryWorld} (h1 : Same a b) (h2 : Same b c) : Same a c :=
  ⟨h2.stores.trans h1.stores, h2.viewing.trans h1.viewing, h2.chats.trans h1.chats⟩

theorem Same.store {w0 w : HistoryWorld} (h : Same w0 w) (p : Nat) : w.store p = w0.store p := by
  simp [HistoryWorld.store, h.stores]

theorem Same.firstHole {w0 w : HistoryWorld} (h : Same w0 w) (p : Nat) : w.firstHole p = w0.firstHole p := by
  have hc : w.chat? p = w0.chat? p := by simp [HistoryWorld.chat?, h.chats]
  unfold HistoryWorld.firstHole
  rw [h.store p, hc]

theorem Same.hV {w0 w : HistoryWorld} (h : Same w0 w) : hV w = hV w0 := by
  unfold Model.hV
  rw [h.viewing]
  congr 1
  exact List.map_congr_left (fun p _ => by rw [h.store p])

/-- Nothing in flight and nothing running: the fill of the first hole has not started. -/
structure Pre (w0 w : HistoryWorld) (s : HState) : Prop where
  reach : HReachable w
  core : w.core = some s
  effects : w.effects = []
  requests : w.requests = []
  confirms : w.confirms = []
  inbox : w.inbox = []
  running : s.running = []
  same : Same w0 w

/-- The fill of `e` started alone: its request is the only thing in flight but timers. -/
structure Started (w0 w : HistoryWorld) (e : Entry) : Prop where
  reach : HReachable w
  same : Same w0 w
  shape : ∃ (s : HState) (f : Fill Token), w.core = some s ∧ s.running = [f] ∧ f.entry = e ∧
    (∃ k, f.stage = .request k) ∧ s.nextToken = f.token.n + 1 ∧
    w.effects = [.send f.token e (bounds e.direction e.count)] ∧ w.requests = [] ∧ w.confirms = [] ∧
    w.inbox = [] ∧ ∀ r ∈ w.answered, r.token ≠ f.token

theorem wanted_of_mem {w : HistoryWorld} {s : HState} (hc : w.core = some s) {e : Entry}
    (he : (Source.view, e) ∈ s.wanted) : e ∈ w.wanted := by
  simp only [HistoryWorld.wanted, hc, Option.map_some, Option.getD_some, List.mem_filterMap]
  exact ⟨(.view, e), he, by simp⟩

theorem feed_same (w : HistoryWorld) (x : History.Input Token) : Same w (w.feed x) := by
  unfold HistoryWorld.feed; split <;> exact ⟨rfl, rfl, rfl⟩

/-- The world after a row that started `e`'s fill alone. -/
def startedWorld (w1 : HistoryWorld) (S : HState) (src : Source) (e : Entry) : HistoryWorld := { w1 with core := some (startedState S src e), effects := w1.effects ++ [.send S.token e (bounds e.direction e.count)] }

theorem started_mk {w0 w1 : HistoryWorld} {S : HState} {src : Source} {e : Entry} (hS : S.running = [])
    (hreach : HReachable (startedWorld w1 S src e))
    (hsame : Same w0 w1) (he : w1.effects = []) (hr : w1.requests = []) (hc : w1.confirms = []) (hi : w1.inbox = [])
    (ha : ∀ r ∈ w1.answered, r.token.n < S.nextToken) : Started w0 (startedWorld w1 S src e) e where
  reach := hreach
  same := ⟨hsame.stores, hsame.viewing, hsame.chats⟩
  shape := by
    refine ⟨startedState S src e, { token := S.token, source := src, entry := e, stage := .request (S.failuresOf e) },
      rfl, by simp [startedState, hS], rfl, ⟨_, rfl⟩, rfl, by simp [startedWorld, he], hr, hc, hi, ?_⟩
    intro r hr' heq
    have := ha r hr'
    rw [heq] at this
    simp [State.token] at this

theorem any_congr_mem {α : Type} (p q : α → Bool) : ∀ l : List α, (∀ x ∈ l, p x = q x) → l.any p = l.any q
  | [], _ => rfl
  | x :: rest, h => by
    simp only [List.any_cons, h x List.mem_cons_self, any_congr_mem p q rest (fun y hy => h y (List.mem_cons_of_mem _ hy))]

theorem ready_congr {s s' : HState} (hr : s'.running = s.running) {e : Entry} (hp : s'.isPaused e = s.isPaused e)
    (hb : s'.backingOff e = s.backingOff e) (src : Source) : s'.ready src e = s.ready src e := by
  unfold State.ready State.busy State.preloading
  rw [hr, hp, hb]

theorem timer_of_empty {w : HistoryWorld} (he : w.effects = []) (hi : w.inbox = []) {t : Token}
    (h : (t.n, 4) ∈ items w) : ∃ j : Nat, w.timers[j]? = some t := by
  rw [mem_items, he, hi] at h
  simp only [List.not_mem_nil, false_and, exists_false, false_or, Prod.mk.injEq] at h
  rcases h with ⟨q, _, h⟩ | ⟨q, _, h⟩ | ⟨t', ht', h1, _⟩
  · omega
  · omega
  · exact timer_index (by rw [← token_ext h1]; exact ht')

theorem start_some {s : HState} {e : Entry} (hready : ∀ x ∈ s.wanted, s.ready x.1 x.2 = true → x.2 = e)
    {src : Source} (hm : (src, e) ∈ s.wanted) (hr : s.ready src e = true) :
    ∃ src', s.start = ⟨startedState s src' e, #[.send s.token e (bounds e.direction e.count)]⟩ := by
  rcases start_only hready with h | h
  · exact h
  · have := start_idle s
    rw [h] at this
    have := not_ready_of_idle this hm
    simp only [Stepped.none] at this
    rw [hr] at this; cases this

/-- The world after a fired timer was delivered, its row having started nothing or the fill. -/
def firedWorld (w : HistoryWorld) (j : Nat) : HistoryWorld := { w with timers := w.timers.eraseIdx j, inbox := [] }

theorem fire_deliver {w : HistoryWorld} {s : HState} (hc : w.core = some s) (hi : w.inbox = []) {j : Nat} {t : Token}
    (ht : w.timers[j]? = some t) :
    HQRun w ((firedWorld w j).feed (.timerFired t)) := by
  have h1 : w.next (.fire j) = some { w with timers := w.timers.eraseIdx j, inbox := w.inbox ++ [.timerFired t] } := by
    simp [HistoryWorld.next, ht]
  have h2 : ({ w with timers := w.timers.eraseIdx j, inbox := w.inbox ++ [.timerFired t] } : HistoryWorld).next
      (.deliver 0) = some ((firedWorld w j).feed (.timerFired t)) := by
    simp [HistoryWorld.next, hc, hi, firedWorld]
  exact .step rfl h1 (.single rfl h2)

/-- The fill's only blocker is its backoff: firing and delivering its timer starts it. -/
theorem phase_backoff {w0 w : HistoryWorld} {s : HState} {e : Entry} (P : Pre w0 w s) {src : Source}
    (hew : (src, e) ∈ s.wanted) (hnp : s.isPaused e = false) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  have m := (hmInv_always P.reach).on s P.core
  have hnr := not_ready_of_idle m.facts.idle hew
  have hb : s.backingOff e = true := by
    cases hb : s.backingOff e
    · rw [ready_of_free P.running hnp hb] at hnr; cases hnr
    · rfl
  obtain ⟨y0, hy0, hy0e, hy0t⟩ : ∃ y0 ∈ s.waiting, y0.entry = e ∧ y0.timer.isSome = true := by
    simp only [State.backingOff, List.any_eq_true, Bool.and_eq_true, beq_iff_eq] at hb
    obtain ⟨y0, hy0, h1, h2⟩ := hb
    exact ⟨y0, hy0, h1, h2⟩
  obtain ⟨t, hy0t'⟩ := Option.isSome_iff_exists.mp hy0t
  obtain ⟨j, hj⟩ := timer_of_empty P.effects P.inbox (m.ev_wait y0 hy0 t hy0t')
  have run := fire_deliver P.core P.inbox hj
  have hfc : (firedWorld w j).core = some s := P.core
  rw [feed_some _ _ hfc] at run
  -- the row: no pause has `t`, the backoff does
  have hnp' : (s.paused.any (·.2 == t)) = false := by
    cases h : s.paused.any (·.2 == t)
    · rfl
    · obtain ⟨q, hq, hqt⟩ := List.any_eq_true.mp h
      simp only [beq_iff_eq] at hqt
      exact absurd (by rw [hqt]; exact hy0t') (paused_waiting_disjoint m.facts.nodup hq hy0)
  have hw' : (s.waiting.any (·.timer == some t)) = true := List.any_eq_true.mpr ⟨y0, hy0, by simp [hy0t']⟩
  let clr : Waiting → Waiting := fun w => if w.timer == some t then { w with timer := none } else w
  let S3 : HState := { s with waiting := s.waiting.map clr }
  have hstep : s.step (.timerFired t) = S3.start := by
    simp only [State.step, State.onTimerFired, hnp', hw']; rfl
  have hback : ∀ e', e' ≠ e → S3.backingOff e' = s.backingOff e' := by
    intro e' hne
    simp only [S3, State.backingOff, List.any_map]
    apply any_congr_mem
    intro w' hw''
    simp only [Function.comp, clr]
    split
    · rename_i htw
      have : w' = y0 := waiting_tok_unique m.facts hw'' hy0 (by simpa using htw) hy0t'
      subst this
      simp [hy0e, Ne.symm hne]
    · rfl
  have hready : ∀ x ∈ S3.wanted, S3.ready x.1 x.2 = true → x.2 = e := by
    intro x hx hrx
    refine Classical.byContradiction fun hne => ?_
    rw [ready_congr (s := s) (s' := S3) rfl rfl (hback x.2 hne)] at hrx
    rw [not_ready_of_idle m.facts.idle hx] at hrx
    cases hrx
  have hbe : S3.backingOff e = false := by
    simp only [S3, State.backingOff, List.any_map, List.any_eq_false, Function.comp, Bool.and_eq_true, beq_iff_eq,
      not_and]
    intro w' hw'' hwe
    simp only [clr]
    have hwe' : w'.entry = e := by simp only [clr] at hwe; split at hwe <;> exact hwe
    have : w' = y0 := waiting_entry_unique m.facts hw'' hy0 (by rw [hy0e]; exact hwe')
    subst this
    simp [hy0t']
  obtain ⟨src', hst⟩ := start_some hready hew (ready_of_free (s := S3) P.running hnp hbe src)
  rw [hstep, hst] at run
  refine ⟨_, run, ?_⟩
  exact started_mk P.running (run.reachable P.reach) (P.same.trans ⟨rfl, rfl, rfl⟩) P.effects P.requests P.confirms rfl
    (fun r hr => m.fresh_a r hr)

theorem Same.refl (w : HistoryWorld) : Same w w := ⟨rfl, rfl, rfl⟩

/-- The fill's pause blocks it: firing and delivering the pause's timer starts it, or leaves only its backoff. -/
theorem phase_pause {w0 w : HistoryWorld} {s : HState} {e : Entry} (P : Pre w0 w s) {src : Source}
    (hew : (src, e) ∈ s.wanted) (hp : s.isPaused e = true) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  have m := (hmInv_always P.reach).on s P.core
  obtain ⟨p0, hp0, hp0e⟩ : ∃ p0 ∈ s.paused, p0.1 = e := by
    simp only [State.isPaused, List.any_eq_true, beq_iff_eq] at hp
    exact hp
  obtain ⟨j, hj⟩ := timer_of_empty P.effects P.inbox (m.ev_paused p0 hp0)
  have run := fire_deliver P.core P.inbox hj
  have hfc : (firedWorld w j).core = some s := P.core
  rw [feed_some _ _ hfc] at run
  let S3 : HState := { s with paused := s.paused.filter (·.2 != p0.2) }
  have hany : (s.paused.any (·.2 == p0.2)) = true := List.any_eq_true.mpr ⟨p0, hp0, by simp⟩
  have hstep : s.step (.timerFired p0.2) = S3.start := by
    simp only [State.step, State.onTimerFired, hany, ite_true]; rfl
  have hpaused : ∀ e', e' ≠ e → S3.isPaused e' = s.isPaused e' := by
    intro e' hne
    simp only [S3, State.isPaused]
    apply any_filter_of
    intro q hq hqe
    simp only [beq_iff_eq] at hqe
    simp only [bne_iff_ne, ne_eq]
    intro hqt
    have := paused_tok_unique m.facts hq hp0 hqt
    rw [this, hp0e] at hqe
    exact hne hqe.symm
  have hready : ∀ x ∈ S3.wanted, S3.ready x.1 x.2 = true → x.2 = e := by
    intro x hx hrx
    refine Classical.byContradiction fun hne => ?_
    rw [ready_congr (s := s) (s' := S3) rfl (hpaused x.2 hne) rfl] at hrx
    rw [not_ready_of_idle m.facts.idle hx] at hrx
    cases hrx
  have hpe : S3.isPaused e = false := by
    simp only [S3, State.isPaused, List.any_eq_false, List.mem_filter, bne_iff_ne, ne_eq, beq_iff_eq, and_imp]
    intro q hq hqt hqe
    exact hqt (by rw [paused_entry_unique m.facts hq hp0 (by rw [hqe, hp0e])])
  rw [hstep] at run
  rcases start_only hready with ⟨src', hst⟩ | hst
  · rw [hst] at run
    exact ⟨_, run, started_mk P.running (run.reachable P.reach) (P.same.trans ⟨rfl, rfl, rfl⟩) P.effects P.requests
      P.confirms rfl (fun r hr => m.fresh_a r hr)⟩
  · rw [hst] at run
    have P' : Pre w0 { firedWorld w j with core := some S3, effects := (firedWorld w j).effects ++ [] } S3 :=
      { reach := by simpa [Stepped.none] using run.reachable P.reach
        core := rfl
        effects := by simp [firedWorld, P.effects]
        requests := P.requests
        confirms := P.confirms
        inbox := rfl
        running := P.running
        same := P.same.trans ⟨rfl, rfl, rfl⟩ }
    obtain ⟨w', r', hst'⟩ := phase_backoff P' hew hpe
    exact ⟨w', run.trans (by simpa [Stepped.none] using r'), hst'⟩

/-- A viewed chat's first hole not yet wanted: the host wants it, which starts it or leaves it paused or backing off. -/
theorem phase_want {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} (P : Pre w0 w s) (hp : p ∈ w.viewing)
    (hfh : w.firstHole p = some e) (hnw : e ∉ w.wanted) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  have m := (hmInv_always P.reach).on s P.core
  have hn : w.next (.want p) = some (w.feed (.wanted .view e)) := by
    simp [HistoryWorld.next, P.core, hp, hfh, hnw]
  have run := HQRun.single rfl hn
  rw [feed_some _ _ P.core] at run
  have hns : (Source.view, e) ∉ s.wanted := fun h => hnw (wanted_of_mem P.core h)
  let S1 : HState := { s with wanted := (.view, e) :: s.wanted }
  have hstep : s.step (.wanted .view e) = S1.start := by
    simp only [State.step, State.onWanted]
    rw [if_neg (by simpa using hns), if_neg (by decide)]
    -- Nothing runs, so nothing gives way to the want.
    have hpre : S1.preempt .view e = Stepped.none S1 := by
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
    exact ⟨_, run, started_mk P.running (run.reachable P.reach) (P.same.trans ⟨rfl, rfl, rfl⟩) P.effects P.requests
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
        same := P.same.trans ⟨rfl, rfl, rfl⟩ }
    have run' : HQRun w { w with core := some S1, effects := w.effects ++ [] } := by simpa [Stepped.none] using run
    have hew : (Source.view, e) ∈ S1.wanted := List.mem_cons_self
    cases hpe : S1.isPaused e
    · obtain ⟨w', r', hst'⟩ := phase_backoff P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩
    · obtain ⟨w', r', hst'⟩ := phase_pause P' hew hpe
      exact ⟨w', run'.trans r', hst'⟩

/-- Phase 1: from nothing in flight and nothing running, a viewed chat's first hole's fill starts alone. -/
theorem phase1 {w0 w : HistoryWorld} {s : HState} {e : Entry} {p : Nat} (P : Pre w0 w s) (hp : p ∈ w.viewing)
    (hfh : w.firstHole p = some e) : ∃ w', HQRun w w' ∧ Started w0 w' e := by
  by_cases hw : e ∈ w.wanted
  · have hew := wanted_mem P.core hw
    cases hpe : s.isPaused e
    · exact phase_backoff P hew hpe
    · exact phase_pause P hew hpe
  · exact phase_want P hp hfh hw

/-! ### Phase 2: the fill's commit closes its hole's top -/

theorem hole_ids {S : List Nat} {h2 c : Nat} (h1 : 1 ≤ h2) (htop : h2 ≤ topId) :
    ∀ i ∈ pageOf S (.range h2 1) (bounds (.range h2 1) c), 1 ≤ i ∧ i ≤ h2 := by
  have hne : h2 ≠ int32Max := by have := topId_lt; omega
  intro i hi
  unfold pageOf at hi
  simp only at hi
  split at hi
  · rename_i hle
    have := (List.mem_filter.mp (List.mem_of_mem_take hi)).2
    simp only [bounds, hle, ite_true, Bool.and_eq_true, Nat.blt_eq] at this
    split at this <;> omega
  · rename_i hle
    have := (List.mem_filter.mp (List.mem_reverse.mp (List.mem_of_mem_take (List.mem_reverse.mp hi)))).2
    simp only [bounds, hle, ite_false, Bool.and_eq_true, Nat.blt_eq, ite_true] at this
    simp only [hne, ite_false] at this
    omega

/-- A first hole's page closes from its oldest id (or 1) up to the hole's top, and holds nothing outside. -/
theorem justified_top {S : List Nat} {p h2 : Nat} {rc : Bool} (h1 : 1 ≤ h2) (htop : h2 ≤ topId) :
    ∃ x, closedBy (holeEntry p h2 rc) (bounds (.range h2 1) hCount)
        (pageOf S (.range h2 1) (bounds (.range h2 1) hCount)) none none false = (x, h2) ∧ 1 ≤ x ∧ x ≤ h2 ∧
      ∀ i ∈ pageOf S (.range h2 1) (bounds (.range h2 1) hCount), x ≤ i ∧ i ≤ h2 := by
  have hids := hole_ids (S := S) (c := hCount) h1 htop
  generalize pageOf S (.range h2 1) (bounds (.range h2 1) hCount) = ids at hids ⊢
  unfold closedBy
  cases hmn : listMin ids with
  | none =>
    have : ids = [] := by cases ids; rfl; simp [listMin] at hmn
    subst this
    refine ⟨1, ?_, Nat.le_refl _, h1, by simp⟩
    have hmin : min h2 topId = h2 := Nat.min_eq_left htop
    have hmin1 : min 1 topId = 1 := Nat.min_eq_left (by decide)
    have hocc : (holeEntry p h2 rc).shape.occupied = false := rfl
    simp only [hocc, Bool.false_eq_true, ite_false, bounds]
    split
    · rename_i hle; have : h2 = 1 := by omega
      subst this; simp [hmin1]
    · simp [hmin, h1]
  | some mn =>
    cases hmx : listMax ids with
    | none => cases ids; simp [listMin] at hmn; simp [listMax] at hmx
    | some mx =>
      simp only [holeEntry]
      have hmnm := listMin_mem hmn
      have hmxm := listMax_mem hmx
      by_cases hle : h2 ≤ 1
      · have : h2 = 1 := by omega
        subst this
        have := hids mx hmxm
        refine ⟨1, by simp [hle]; omega, Nat.le_refl _, Nat.le_refl _, fun i hi => hids i hi⟩
      · have := hids mn hmnm
        refine ⟨mn, by simp [hle]; omega, this.1, this.2, fun i hi => ⟨listMin_le hmn i hi, (hids i hi).2⟩⟩

theorem perm_insertByDistance (e x : Nat) : ∀ l : List Nat, (insertByDistance e x l).Perm (x :: l)
  | [] => by simp [insertByDistance]
  | y :: rest => by
    unfold insertByDistance
    split
    · exact List.Perm.refl _
    · exact ((perm_insertByDistance e x rest).cons y).trans (List.Perm.swap x y rest)

theorem perm_orderByDistance (e : Nat) : ∀ l : List Nat, (orderByDistance e l).Perm l
  | [] => by simp [orderByDistance]
  | y :: rest => by
    have ih := perm_orderByDistance e rest
    simp only [orderByDistance, List.foldr_cons] at ih ⊢
    exact (perm_insertByDistance e y _).trans (ih.cons y)

theorem dist_self (e : Nat) : dist e e = 0 := by simp [dist]

theorem dist_pos {z e : Nat} (h : z ≠ e) : 0 < dist z e := by unfold dist; split <;> omega

theorem head_orderByDistance (e : Nat) : ∀ l : List Nat, e ∈ l → ∃ rest, orderByDistance e l = e :: rest
  | [], h => by simp at h
  | y :: rest, h => by
    simp only [orderByDistance, List.foldr_cons]
    by_cases hr : e ∈ rest
    · obtain ⟨r', hr'⟩ := head_orderByDistance e rest hr
      simp only [orderByDistance] at hr'
      rw [hr']
      refine ⟨insertByDistance e y r', ?_⟩
      rw [insertByDistance.eq_2]
      have hd : ¬ (dist y e < dist e e) := by rw [dist_self]; omega
      have hd2 : dist y e = dist e e → ¬ y < e := fun h1 h2 => by
        rw [dist_self] at h1; unfold dist at h1; split at h1 <;> omega
      rw [if_neg (by
        simp only [Bool.or_eq_true, decide_eq_true_eq, Bool.and_eq_true, beq_iff_eq]
        exact fun h => h.elim hd (fun h' => hd2 h'.1 h'.2))]
    · have hy : y = e := by
        rcases List.mem_cons.mp h with h | h
        · exact h.symm
        · exact absurd h hr
      subst hy
      have hperm := perm_orderByDistance y rest
      simp only [orderByDistance] at hperm
      generalize rest.foldr (insertByDistance y) [] = O at hperm ⊢
      cases O with
      | nil => exact ⟨[], rfl⟩
      | cons z r' =>
        have hz : z ≠ y := fun hz => hr (hperm.subset (by rw [hz]; exact List.mem_cons_self))
        refine ⟨z :: r', ?_⟩
        rw [insertByDistance.eq_2, if_pos]
        simp [dist_self, dist_pos hz]

/-- The cut of a confirmation over candidates at or below the edge `h2`, each once: it keeps `h2`. -/
theorem cut_keeps_top {cands : List Nat} (hn : cands.Nodup) {x h2 : Nat} (hx : x ≤ h2) (hin : ∀ c ∈ cands, c ≤ h2)
    (limit : Nat) :
    ∃ c1, (((orderByDistance h2 cands).drop (max 1 limit)).foldl (fun (r : Nat × Nat) id =>
      if id < h2 then (max r.1 (id + 1), r.2) else (r.1, min r.2 (id - 1))) (x, h2)) = (c1, h2) ∧ x ≤ c1 ∧ c1 ≤ h2 := by
  have hperm := perm_orderByDistance h2 cands
  have hnO : (orderByDistance h2 cands).Nodup := hperm.nodup_iff.mpr hn
  have hbelow : ∀ id ∈ (orderByDistance h2 cands).drop (max 1 limit), id < h2 := by
    intro id hid
    have hmem := hperm.subset (List.mem_of_mem_drop hid)
    have := hin id hmem
    refine Nat.lt_of_le_of_ne this fun heq => ?_
    subst heq
    obtain ⟨rest, hr⟩ := head_orderByDistance id cands hmem
    rw [hr] at hid hnO
    have hn1 : max 1 limit = (max 1 limit - 1) + 1 := by omega
    rw [hn1, List.drop_succ_cons] at hid
    exact (List.nodup_cons.mp hnO).1 (List.mem_of_mem_drop hid)
  generalize (orderByDistance h2 cands).drop (max 1 limit) = L at hbelow
  have key : ∀ (L : List Nat) (r : Nat × Nat), (∀ id ∈ L, id < h2) → r.2 = h2 → x ≤ r.1 → r.1 ≤ h2 →
      ∃ c1, L.foldl (fun (r : Nat × Nat) id => if id < h2 then (max r.1 (id + 1), r.2) else (r.1, min r.2 (id - 1)))
        r = (c1, h2) ∧ x ≤ c1 ∧ c1 ≤ h2 := by
    intro L
    induction L with
    | nil => intro r _ h2' h3 h4; exact ⟨r.1, by simp [← h2'], h3, h4⟩
    | cons id rest ih =>
      intro r hL h2' h3 h4
      simp only [List.foldl_cons]
      have hid := hL id List.mem_cons_self
      rw [if_pos hid]
      exact ih _ (fun j hj => hL j (List.mem_cons_of_mem _ hj)) h2' (by simp; omega) (by simp; omega)
  exact key L (x, h2) hbelow rfl (Nat.le_refl _) hx

theorem record_app {w : HistoryWorld} {A : List PageRec} {r : PageRec} (hw : w.answered = A ++ [r])
    (hA : ∀ q ∈ A, q.token ≠ r.token) : w.record? r.token = some r := by
  unfold HistoryWorld.record?
  rw [hw, List.find?_append]
  have : A.find? (·.token == r.token) = none := List.find?_eq_none.mpr (fun q hq => by simp [hA q hq])
  simp [this]

theorem setRecord_app {w : HistoryWorld} {A : List PageRec} {r r' : PageRec} (hw : w.answered = A ++ [r])
    (hA : ∀ q ∈ A, q.token ≠ r.token) (ht : r'.token = r.token) : (w.setRecord r').answered = A ++ [r'] := by
  simp only [HistoryWorld.setRecord, hw, List.map_append, List.map_cons, List.map_nil, ht, beq_self_eq_true, ite_true]
  congr 1
  conv => rhs; rw [← List.map_id A]
  apply List.map_congr_left
  intro q hq
  simp [hA q hq]

theorem step_answered {s : HState} {f : Fill Token} (hr : s.running = [f]) {k : Nat} (hk : f.stage = .request k)
    (c : Token) (ids : List Nat) (t o : Option Nat) :
    s.step (.answered f.token (.page c ids t o false)) =
      s.afterPage f (some c) (closedBy f.entry (bounds f.entry.direction f.entry.count) ids t o false) ids k := by
  simp [State.step, State.fill?, hr, hk, State.onAnswer]

theorem step_candidates {s : HState} {f : Fill Token} (hr : s.running = [f]) {c : Option Token} {cl : Nat × Nat}
    {k : Nat} (hk : f.stage = .reading c cl k) (ids : List Nat) :
    s.step (.candidates f.token ids) = s.onCandidates f c cl k ids := by
  simp [State.step, State.fill?, hr, hk]

theorem step_confirmed {s : HState} {f : Fill Token} (hr : s.running = [f]) {c : Option Token} {cl : Nat × Nat}
    {k : Nat} (hk : f.stage = .confirming c cl k) (gone : List Nat) :
    s.step (.confirmed f.token gone) = s.onConfirmed f c cl gone := by
  simp [State.step, State.fill?, hr, hk]

theorem replace_single {s : HState} {f : Fill Token} (hr : s.running = [f]) (st : Stage Token) :
    (s.replace f st).running = [{ f with token := s.token, stage := st }] ∧
      (s.replace f st).nextToken = s.nextToken + 1 := by
  simp [State.replace, hr]

theorem hV_lt {w w' : HistoryWorld} (hv : w'.viewing = w.viewing) {p : Nat} (hp : p ∈ w.viewing)
    (hle : ∀ q, holeLen (w'.store q).holes ≤ holeLen (w.store q).holes)
    (hlt : holeLen (w'.store p).holes < holeLen (w.store p).holes) : hV w' < hV w := by
  unfold hV; rw [hv]
  have := sum_le_sub w.viewing (fun q => holeLen (w'.store q).holes) (fun q => holeLen (w.store q).holes) 1
    (fun q _ => hle q) p hp (by omega)
  omega

/-- The fill's commit: guarded by its own page, it closes a range holding its hole's top, so the measure drops. -/
theorem commit_progress {w0 W : HistoryWorld} (hs : Same w0 W) (hh : HolesOk W) {t : Token} {plan : Plan Token}
    {r : PageRec} (hcont : plan.content = some r.token) (hrec : W.record? r.token = some r) (hgaps : r.gaps = W.gaps)
    (hval : r.entry.shape.validates = false) (hok : W.closeOk r plan.closed = true) {p : Nat} (hpeer : r.entry.key.peer = p) (hp : p ∈ w0.viewing)
    {hs0 : Nat × Nat} (hhole : hs0 ∈ (W.store p).holes) {i : Nat} (hi1 : hs0.1 ≤ i) (hi2 : i ≤ hs0.2)
    (hc1 : plan.closed.1 ≤ i) (hc2 : i ≤ plan.closed.2) :
    hV (W.commit t plan) < hV w0 := by
  have hle : plan.closed.1 ≤ plan.closed.2 := by
    simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq] at hok; exact hok.2
  have hW : W.commit t plan = { W.setStore p (commitStore (W.store p)
      (r.ids.filter fun i => !W.deleted.contains (p, i)) (r.gone.getD []) true plan.closed) with
      answered := W.answered.filter (·.token != r.token),
      inbox := W.inbox ++ [History.Input.committed t .applied] } := by
    unfold HistoryWorld.commit
    simp only [hcont, Option.bind_some, hrec, hval, hgaps, bne_self_eq_false, Bool.false_eq_true, ite_false, hok,
      ite_true, hpeer]
  rw [← hs.hV, hW]
  refine hV_lt rfl (by rw [hs.viewing]; exact hp) (fun q => ?_) ?_
  · show holeLen ((W.setStore p _).store q).holes ≤ _
    rw [store_setStore]
    split
    · rename_i hq; subst hq
      exact subtract_len_le (fun x hx => (hh.holes _ x hx).2.1) hle
    · exact Nat.le_refl _
  · show holeLen ((W.setStore p _).store p).holes < _
    rw [store_setStore_same]
    exact subtract_len_lt (fun x hx => (hh.holes _ x hx).2.1) hle hhole hi1 hi2 hc1 hc2

theorem safeShape_hole (p h2 : Nat) (rc : Bool) (h1 : 1 ≤ h2) (htop : h2 ≤ topId) :
    safeShape (holeEntry p h2 rc) = true := by
  simp only [safeShape, holeEntry, hCount]
  split
  · simp; omega
  · simp; omega

theorem edge_hole {x h2 : Nat} (hx : 1 ≤ x) (hxh : x ≤ h2) : edge (.range h2 1) (x, h2) = h2 := by
  simp only [edge]; split <;> omega

def p2Ids (w : HistoryWorld) (e : Entry) : List Nat := pageOf (w.serverIds e.key.peer) e.direction (bounds e.direction e.count)

def p2Rec (w : HistoryWorld) (t : Token) (e : Entry) : PageRec := { token := t, gaps := w.gaps, entry := e, b := bounds e.direction e.count, ids := p2Ids w e, total := serverTotal (w.serverIds e.key.peer), offset := serverOffset (w.serverIds e.key.peer) e.direction, next := w.nextId }

def p2Answer (w : HistoryWorld) (t : Token) (e : Entry) : History.Input Token := .answered t (.page t (p2Ids w e) (serverTotal (w.serverIds e.key.peer)) (serverOffset (w.serverIds e.key.peer) e.direction) false)

def p2World1 (w : HistoryWorld) (t : Token) (e : Entry) : HistoryWorld := { w with effects := [], requests := [(t, e, bounds e.direction e.count, w.gaps)] }

def p2World2 (w : HistoryWorld) (t : Token) (e : Entry) : HistoryWorld := { w with effects := [], requests := [], answered := w.answered ++ [p2Rec w t e], inbox := [p2Answer w t e] }

def p2World3 (w : HistoryWorld) (s : HState) (t : Token) (e : Entry) : HistoryWorld := { w with effects := (s.step (p2Answer w t e)).effects.toList, requests := [], answered := w.answered ++ [p2Rec w t e], inbox := [], core := some (s.step (p2Answer w t e)).state }

/-- The prefix of Phase 2: the request is sent and answered, and the answer delivered. -/
theorem phase2_prefix {w0 w : HistoryWorld} {e : Entry} (St : Started w0 w e) :
    ∃ (s : HState) (f : Fill Token) (k : Nat), s.running = [f] ∧ f.entry = e ∧ f.stage = .request k ∧
      s.nextToken = f.token.n + 1 ∧ (∀ q ∈ w.answered, q.token ≠ f.token) ∧ w.confirms = [] ∧
      HQRun w (p2World3 w s f.token e) := by
  obtain ⟨s, f, hc, hrun, hfe, ⟨k, hk⟩, hnt, heff, hreq, hcf, hinb, hans⟩ := St.shape
  refine ⟨s, f, k, hrun, hfe, hk, hnt, hans, hcf, ?_⟩
  have h1 : w.next (.perform 0) = some (p2World1 w f.token e) := by
    simp [HistoryWorld.next, heff, HistoryWorld.performEffect, hreq, p2World1]
  have h2 : (p2World1 w f.token e).next (.answer 0) = some (p2World2 w f.token e) := by
    simp [HistoryWorld.next, p2World1, p2World2, hinb, p2Rec, p2Answer, p2Ids, HistoryWorld.serverIds,
      HistoryWorld.chat?]
  have h3 : (p2World2 w f.token e).next (.deliver 0) = some (p2World3 w s f.token e) := by
    simp only [HistoryWorld.next, p2World2, hc, Option.isSome_some, ite_true, List.getElem?_cons_zero,
      Option.map_some, List.eraseIdx_cons_zero]
    rw [feed_some _ _ rfl]
    simp [p2World3, hc]
  exact .step rfl h1 (.step rfl h2 (.single rfl h3))

/-- The last step of Phase 2: the commit performed. -/
theorem finish_commit {w0 W : HistoryWorld} (hreach : HReachable W) (hs : Same w0 W) {t : Token} {plan : Plan Token}
    (heff : W.effects = [.commit t plan]) {r : PageRec} (hcont : plan.content = some r.token)
    (hrec : W.record? r.token = some r) (hgaps : r.gaps = W.gaps) (hval : r.entry.shape.validates = false)
    (hok : ({ W with effects := [] } : HistoryWorld).closeOk r plan.closed = true) {p : Nat}
    (hpeer : r.entry.key.peer = p) (hp : p ∈ w0.viewing) {hs0 : Nat × Nat} (hhole : hs0 ∈ (W.store p).holes) {i : Nat}
    (hi1 : hs0.1 ≤ i) (hi2 : i ≤ hs0.2) (hc1 : plan.closed.1 ≤ i) (hc2 : i ≤ plan.closed.2) :
    ∃ w', HQRun W w' ∧ hV w' < hV w0 := by
  have hn : W.next (.perform 0) = some (({ W with effects := [] } : HistoryWorld).commit t plan) := by
    simp [HistoryWorld.next, heff, HistoryWorld.performEffect]
  have hh := holesOk_always hreach
  refine ⟨_, .single rfl hn, ?_⟩
  exact commit_progress (W := { W with effects := [] }) (hs.trans ⟨rfl, rfl, rfl⟩) ⟨hh.holes, hh.stored, hh.ids⟩
    hcont hrec hgaps hval hok hpeer hp hhole hi1 hi2 hc1 hc2

def candsOf (W : HistoryWorld) (r : PageRec) : List Nat :=
  (W.store r.entry.key.peer).stored.filter fun i => inRange r.justified i && !r.ids.contains i

theorem readCandidates_found {W : HistoryWorld} {t : Token} {r : PageRec} (hr : W.record? t = some r) (tk : Token)
    (entry : Entry) (closed : Nat × Nat) (ids : List Nat) :
    W.performEffect (.readCandidates tk entry closed ids (some t)) =
      { W.setRecord { r with cands := some (candsOf W r) } with
        inbox := W.inbox ++ [.candidates tk ((candsOf W r).filter (inRange closed))] } := by
  simp [HistoryWorld.performEffect, hr, candsOf]

theorem confirm_found {W : HistoryWorld} {t : Token} {r : PageRec} (hr : W.record? t = some r) (tk : Token)
    (entry : Entry) (batch : List Nat) :
    W.performEffect (.confirm tk entry batch (some t)) =
      { W.setRecord { r with batch, gone := none } with
        confirms := W.confirms ++ [(tk, some t, entry.key.peer, batch)] } := by
  simp [HistoryWorld.performEffect, hr]

def goneOf (W : HistoryWorld) (r : PageRec) (batch : List Nat) : List Nat :=
  batch.filter fun id => !(W.serverIds r.entry.key.peer).contains id && (W.store r.entry.key.peer).stored.contains id

def foundOf (W : HistoryWorld) (r : PageRec) (batch : List Nat) : List Nat :=
  batch.filter fun id => (W.serverIds r.entry.key.peer).contains id

/-- A world whose confirmation was answered: the record updated, the answer in the inbox. -/
def answeredWorld (W : HistoryWorld) (r : PageRec) (tk : Token) (G : List Nat) : HistoryWorld := { W.setRecord r with confirms := [], inbox := W.inbox ++ [.confirmed tk G] }

theorem confirmAnswer_found {W : HistoryWorld} {t tk : Token} {r : PageRec} (hr : W.record? t = some r) {peer : Nat}
    {batch : List Nat} (hc : W.confirms = [(tk, some t, peer, batch)]) :
    W.next (.confirmAnswer 0) =
      some (answeredWorld W { r with batch, gone := some (goneOf W r batch), found := some (foundOf W r batch) } tk
        (goneOf W r batch)) := by
  simp [HistoryWorld.next, hc, hr, goneOf, foundOf, answeredWorld]

/-- A world whose only input was delivered to its machine `sm`. -/
def fedWorld (W : HistoryWorld) (sm : HState) (x : History.Input Token) : HistoryWorld := { W with inbox := [], core := some (sm.step x).state, effects := W.effects ++ (sm.step x).effects.toList }

theorem deliver_single {W : HistoryWorld} {sm : HState} {x : History.Input Token} (hc : W.core = some sm)
    (hi : W.inbox = [x]) : W.next (.deliver 0) = some (fedWorld W sm x) := by
  simp only [HistoryWorld.next, hc, Option.isSome_some, ite_true, hi, List.getElem?_cons_zero, Option.map_some,
    List.eraseIdx_cons_zero, Option.some.injEq]
  rw [feed_some _ _ rfl]
  rfl

theorem perform_single {W : HistoryWorld} {E : History.Effect Token} (he : W.effects = [E]) :
    W.next (.perform 0) = some (({ W with effects := [] } : HistoryWorld).performEffect E) := by
  simp [HistoryWorld.next, he]

theorem phase2 {w0 w : HistoryWorld} {p h2 : Nat} (St : Started w0 w (holeEntry p h2 (w0.reconciles p)))
    (hp : p ∈ w0.viewing) {hs0 : Nat × Nat} (hhole : hs0 ∈ (w0.store p).holes) (htop : hs0.2 = h2) :
    ∃ w', HQRun w w' ∧ hV w' < hV w0 := by
  have hh := holesOk_always St.reach
  have hhole' : hs0 ∈ (w.store p).holes := by rw [St.same.store]; exact hhole
  have hwell := hh.holes p hs0 hhole'
  unfold WellHole at hwell
  have h1 : 1 ≤ h2 := by omega
  have htop' : h2 ≤ topId := by omega
  generalize hrc : w0.reconciles p = rc at St
  obtain ⟨s, f, k, hrun, hfe, hk, hnt, hans, hcf0, run⟩ := phase2_prefix St
  obtain ⟨x, hJ, hx1, hxh, hids⟩ := justified_top (S := w.serverIds p) (p := p) (rc := rc) h1 htop'
  have hstep : s.step (p2Answer w f.token (holeEntry p h2 rc)) = s.afterPage f (some f.token)
      (x, h2) (p2Ids w (holeEntry p h2 rc)) k := by
    have := step_answered hrun hk f.token (p2Ids w (holeEntry p h2 rc)) (serverTotal (w.serverIds (holeEntry p h2 rc).key.peer))
      (serverOffset (w.serverIds (holeEntry p h2 rc).key.peer) (holeEntry p h2 rc).direction)
    rw [hfe, closedBy_range_counts (holeEntry p h2 rc) _ _ _ _ none none rfl] at this
    rw [← hJ]
    exact this
  have hJr : (p2Rec w f.token (holeEntry p h2 rc)).justified = (x, h2) := by
    unfold PageRec.justified
    rw [closedBy_range_counts (p2Rec w f.token (holeEntry p h2 rc)).entry _ _ _ _ none none rfl]
    exact hJ
  have hrec : (p2World3 w s f.token (holeEntry p h2 rc)).record? f.token = some (p2Rec w f.token (holeEntry p h2 rc)) :=
    record_app (w := p2World3 w s f.token (holeEntry p h2 rc)) (r := p2Rec w f.token (holeEntry p h2 rc))
      (A := w.answered) rfl hans
  have hrcw : (p2World3 w s f.token (holeEntry p h2 rc)).reconciles p = rc := by
    rw [← hrc]; simp [HistoryWorld.reconciles, HistoryWorld.chat?, p2World3, St.same.chats]
  have hsame3 : Same w0 (p2World3 w s f.token (holeEntry p h2 rc)) := St.same.trans ⟨rfl, rfl, rfl⟩
  have hreach3 := run.reachable St.reach
  cases rc with
  | false =>
    have heff : (p2World3 w s f.token (holeEntry p h2 false)).effects = [.commit s.token
        { entry := holeEntry p h2 false, content := some f.token, closed := (x, h2), gone := [] }] := by
      simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [holeEntry]
    have hok : ({ p2World3 w s f.token (holeEntry p h2 false) with effects := [] } : HistoryWorld).closeOk
        (p2Rec w f.token (holeEntry p h2 false)) (x, h2) = true := by
      have : ({ p2World3 w s f.token (holeEntry p h2 false) with effects := [] } : HistoryWorld).reconciles p = false :=
        hrcw
      simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq]
      refine ⟨⟨⟨⟨⟨safeShape_hole p h2 false h1 htop', rfl⟩, by rw [hJr]; exact Nat.le_refl _⟩,
        by rw [hJr]; exact Nat.le_refl _⟩, ?_⟩, hxh⟩
      show (!(({ p2World3 w s f.token (holeEntry p h2 false) with effects := [] } : HistoryWorld).reconciles p) || _) =
        true
      rw [this]; rfl
    obtain ⟨w', r', hlt⟩ := finish_commit (p := p) (i := h2) (r := p2Rec w f.token (holeEntry p h2 false)) hreach3 hsame3 heff
      rfl hrec rfl rfl hok rfl hp
      (by rw [hsame3.store]; exact hhole) (by omega) (by omega) (by simp; omega) (by simp)
    · exact ⟨w', run.trans r', hlt⟩
  | true =>
    have hW3core : (p2World3 w s f.token (holeEntry p h2 true)).core =
        some (s.replace f (.reading (some f.token) (x, h2) k)) := by
      simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [holeEntry]
    have hW3eff : (p2World3 w s f.token (holeEntry p h2 true)).effects =
        [.readCandidates s.token (holeEntry p h2 true) (x, h2) (p2Ids w (holeEntry p h2 true)) (some f.token)] := by
      simp only [p2World3]; rw [hstep]; simp only [State.afterPage, hfe]; simp [holeEntry]
    have hrecV3 : ({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld).record? f.token =
        some (p2Rec w f.token (holeEntry p h2 true)) := hrec
    have h4 := readCandidates_found hrecV3 s.token (holeEntry p h2 true) (x, h2) (p2Ids w (holeEntry p h2 true))
    have hn4 : (p2World3 w s f.token (holeEntry p h2 true)).next (.perform 0) = some
        (({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld).performEffect
          (.readCandidates s.token (holeEntry p h2 true) (x, h2) (p2Ids w (holeEntry p h2 true)) (some f.token))) := by
      simp [HistoryWorld.next, hW3eff]
    rw [h4] at hn4
    -- name the world before the read and its record
    have hV3same : Same w0 ({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld) :=
      hsame3.trans ⟨rfl, rfl, rfl⟩
    have hV3ans : ({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld).answered =
        w.answered ++ [p2Rec w f.token (holeEntry p h2 true)] := rfl
    have hV3core : ({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld).core =
        some (s.replace f (.reading (some f.token) (x, h2) k)) := hW3core
    have hV3gaps : ({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld).gaps = w.gaps :=
      rfl
    have hV3reach : HReachable (({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld).performEffect
        (.readCandidates s.token (holeEntry p h2 true) (x, h2) (p2Ids w (holeEntry p h2 true)) (some f.token))) := by
      rw [h4]; exact HReachable.step hreach3 hn4
    rw [h4] at hV3reach
    have hV3inbox : ({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld).inbox = [] := rfl
    have hV3conf : ({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld).confirms = [] :=
      hcf0
    have hV3eff : ({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld).effects = [] := rfl
    generalize ({ p2World3 w s f.token (holeEntry p h2 true) with effects := [] } : HistoryWorld) = V3
      at hn4 hV3same hV3ans hV3core hV3gaps hV3reach hrecV3 hV3inbox hV3conf hV3eff
    generalize hR0 : p2Rec w f.token (holeEntry p h2 true) = R0 at hn4 hV3ans hrecV3 hV3reach hJr
    have hR0tok : R0.token = f.token := by rw [← hR0]; rfl
    have hR0gaps : R0.gaps = w.gaps := by rw [← hR0]; rfl
    have hR0peer : R0.entry.key.peer = p := by rw [← hR0]; rfl
    have hR0entry : R0.entry = holeEntry p h2 true := by rw [← hR0]; rfl
    have hR0b : R0.b = bounds (holeEntry p h2 true).direction (holeEntry p h2 true).count := by rw [← hR0]; rfl
    have hans0 : ∀ q ∈ w.answered, q.token ≠ R0.token := fun q hq => by rw [hR0tok]; exact hans q hq
    have hstV3 : (V3.store p).stored.Nodup := by rw [hV3same.store, ← St.same.store]; exact hh.stored p
    generalize hC : candsOf V3 R0 = C at hn4 hV3reach
    have hCin : ∀ c ∈ C, x ≤ c ∧ c ≤ h2 := by
      intro c hc
      rw [← hC] at hc
      simp only [candsOf, List.mem_filter, hJr, inRange, Bool.and_eq_true, decide_eq_true_eq] at hc
      exact hc.2.1
    have hCnd : C.Nodup := by
      rw [← hC]; unfold candsOf; rw [hR0peer]; exact hstV3.sublist List.filter_sublist
    have hC' : C.filter (inRange (x, h2)) = C :=
      List.filter_eq_self.mpr (fun c hc => by have := hCin c hc; simp [inRange]; omega)
    rw [hC'] at hn4 hV3reach
    have hs1 := replace_single hrun (.reading (some f.token) (x, h2) k)
    have hW4core : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).core = some (s.replace f (.reading (some f.token) (x, h2) k)) := hV3core
    have hW4inbox : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).inbox = [.candidates s.token C] := by simp [hV3inbox]
    have hW4ans : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).answered = w.answered ++ [{ R0 with cands := some C }] := setRecord_app hV3ans hans0 rfl
    have hW4same : Same w0 ({ V3.setRecord { R0 with cands := some C } with
        inbox := V3.inbox ++ [.candidates s.token C] } : HistoryWorld) := hV3same.trans ⟨rfl, rfl, rfl⟩
    have hW4eff : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).effects = [] := hV3eff
    have hW4conf : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).confirms = [] := hV3conf
    have hW4gaps : ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld).gaps = w.gaps := hV3gaps
    generalize ({ V3.setRecord { R0 with cands := some C } with inbox := V3.inbox ++ [.candidates s.token C] } :
        HistoryWorld) = W4 at hn4 hV3reach hW4core hW4inbox hW4ans hW4same hW4eff hW4conf hW4gaps
    have hn5 := deliver_single hW4core hW4inbox
    have hreach5 := HReachable.step hV3reach hn5
    have hstep5 := step_candidates hs1.1 (rfl : ({ f with token := s.token, stage := .reading (some f.token) (x, h2) k } :
      Fill Token).stage = _) C
    have run5 : HQRun w (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C)) :=
      run.trans (.step rfl hn4 (.single rfl hn5))
    have hsame5 : Same w0 (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C)) :=
      hW4same.trans ⟨rfl, rfl, rfl⟩
    have hrc5 : ∀ (W : HistoryWorld), Same w0 W → W.reconciles p = true := fun W hW => by
      rw [← hrc]; simp [HistoryWorld.reconciles, HistoryWorld.chat?, hW.chats]
    have hJR : ∀ (cs : Option (List Nat)) (bt : List Nat) (g fd : Option (List Nat)),
        ({ R0 with cands := cs, batch := bt, gone := g, found := fd } : PageRec).justified = (x, h2) :=
      fun _ _ _ _ => hJr
    have hJR0 : ∀ (cs : Option (List Nat)) (bt : List Nat) (g : Option (List Nat)),
        ({ R0 with cands := cs, batch := bt, gone := g } : PageRec).justified = (x, h2) := fun _ _ _ => hJr
    have hhole5 : hs0 ∈ ((fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k))
        (.candidates s.token C)).store p).holes := by rw [hsame5.store]; exact hhole
    cases hCe : C with
    | nil =>
      have heff5 : (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token [])).effects =
          [.commit (s.replace f (.reading (some f.token) (x, h2) k)).token
            { entry := holeEntry p h2 true, content := some f.token, closed := (x, h2), gone := [] }] := by
        simp only [fedWorld]; rw [hCe] at hstep5; rw [hstep5]; simp [State.onCandidates, hW4eff, hfe]
      have hrec5 : (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token [])).record?
          ({ R0 with cands := some [] } : PageRec).token = some { R0 with cands := some [] } := by
        rw [hCe] at hW4ans; exact record_app hW4ans hans0
      have hok : ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token []) with
          effects := [] } : HistoryWorld).closeOk { R0 with cands := some [] } (x, h2) = true := by
        have hrc' := hrc5 { fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token []) with
          effects := [] } (by rw [hCe] at hsame5; exact hsame5.trans ⟨rfl, rfl, rfl⟩)
        simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq]
        refine ⟨⟨⟨⟨⟨by rw [hR0entry]; exact safeShape_hole p h2 true h1 htop', by rw [hR0b, hR0entry]⟩,
          by rw [hJR0]; exact Nat.le_refl _⟩, by rw [hJR0]; exact Nat.le_refl _⟩, ?_⟩, hxh⟩
        rw [hR0peer, hrc']; rfl
      rw [hCe] at hreach5 hsame5 hhole5 run5
      obtain ⟨w', r', hlt⟩ := finish_commit (p := p) (i := h2) (r := { R0 with cands := some [] }) hreach5 hsame5
        heff5 (by simp [hR0tok]) hrec5 (by rw [← hW4gaps] at hR0gaps; exact hR0gaps) (by simp [hR0entry, holeEntry]) hok hR0peer hp hhole5
        (by omega) (by omega) (by simp; omega) (by simp)
      exact ⟨w', run5.trans r', hlt⟩
    | cons c0 rest =>
      have hCne : C.isEmpty = false := by rw [hCe]; rfl
      have hpos : ∀ c ∈ C, 0 < c := fun c hc => by have := hCin c hc; omega
      have hsafe := confirmPlan_safe (.range h2 1) (x, h2) C confirmationLimit hpos
      obtain ⟨c1, hc1, hxc1, hc1h⟩ := cut_keeps_top hCnd hxh (fun c hc => (hCin c hc).2) confirmationLimit
      have hcut : (confirmPlan (.range h2 1) (x, h2) C confirmationLimit).2 = (c1, h2) := by
        unfold confirmPlan; simp only [edge_hole hx1 hxh]; exact hc1
      generalize hP : confirmPlan (.range h2 1) (x, h2) C confirmationLimit = P at hsafe hcut
      obtain ⟨batch, cut⟩ := P
      simp only at hcut hsafe
      subst hcut
      have heff5 : (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C)).effects =
          [.confirm (s.replace f (.reading (some f.token) (x, h2) k)).token (holeEntry p h2 true) batch
            (some f.token)] := by
        simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hW4eff, hfe, holeEntry, hP]
      have hcore5 : (fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C)).core =
          some ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k)) := by
        simp only [fedWorld]; rw [hstep5]; simp [State.onCandidates, hCne, hfe, holeEntry, hP]
      -- the confirmation is performed
      have hans1 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C } : PageRec).token := hans0
      have hrecV5 : ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).record? f.token = some { R0 with cands := some C } := by
        have := record_app (w := { fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k))
          (.candidates s.token C) with effects := [] }) hW4ans hans1
        rw [← hR0tok]
        exact this
      have hn6 := perform_single heff5
      rw [confirm_found hrecV5] at hn6
      have hreach6 := HReachable.step hreach5 hn6
      have hW6conf : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p h2 true).key.peer,
              batch)] } : HistoryWorld).confirms =
          [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, p, batch)] := by
        simp [fedWorld, hW4conf, holeEntry]
      have hW6ans : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p h2 true).key.peer,
              batch)] } : HistoryWorld).answered =
          w.answered ++ [{ R0 with cands := some C, batch := batch, gone := none }] :=
        setRecord_app (w := { fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] }) hW4ans hans1 rfl
      have hW6core : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p h2 true).key.peer,
              batch)] } : HistoryWorld).core = some ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k)) := hcore5
      have hW6inbox : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p h2 true).key.peer,
              batch)] } : HistoryWorld).inbox = [] := rfl
      have hW6same : Same w0 ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p h2 true).key.peer,
              batch)] } : HistoryWorld) := hsame5.trans ⟨rfl, rfl, rfl⟩
      have hW6eff : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p h2 true).key.peer,
              batch)] } : HistoryWorld).effects = [] := rfl
      have hW6gaps : ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p h2 true).key.peer,
              batch)] } : HistoryWorld).gaps = w.gaps := hW4gaps
      generalize ({ ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
          effects := [] } : HistoryWorld).setRecord { R0 with cands := some C, batch := batch, gone := none } with
          confirms := ({ fedWorld W4 (s.replace f (.reading (some f.token) (x, h2) k)) (.candidates s.token C) with
            effects := [] } : HistoryWorld).confirms ++
            [((s.replace f (.reading (some f.token) (x, h2) k)).token, some f.token, (holeEntry p h2 true).key.peer,
              batch)] } : HistoryWorld) = W6 at hn6 hreach6 hW6conf hW6ans hW6core hW6inbox hW6same hW6gaps hW6eff
      have hans2 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := none } :
          PageRec).token := hans0
      have hrecW6 : W6.record? f.token = some { R0 with cands := some C, batch := batch, gone := none } := by
        have := record_app hW6ans hans2
        rw [← hR0tok]; exact this
      have hn7 := confirmAnswer_found hrecW6 hW6conf
      have hreach7 := HReachable.step hreach6 hn7
      generalize hG : goneOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = G at hn7 hreach7
      generalize foundOf W6 { R0 with cands := some C, batch := batch, gone := none } batch = FD at hn7 hreach7
      have hW7core : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).core = some ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k)) := hW6core
      have hW7inbox : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).inbox = [.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G] := by
        simp [answeredWorld, HistoryWorld.setRecord, hW6inbox]
      have hW7ans : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).answered = w.answered ++ [{ R0 with cands := some C, batch := batch, gone := some G, found := some FD }] :=
        setRecord_app hW6ans hans2 rfl
      have hW7same : Same w0 (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G) := hW6same.trans ⟨rfl, rfl, rfl⟩
      have hW7eff : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).effects = [] := hW6eff
      have hW7gaps : (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G).gaps = w.gaps := hW6gaps
      generalize (answeredWorld W6 { R0 with cands := some C, batch := batch, gone := some G, found := some FD }
          (s.replace f (.reading (some f.token) (x, h2) k)).token G) = W7 at hn7 hreach7 hW7core hW7inbox hW7ans hW7same hW7eff hW7gaps
      have hn8 := deliver_single hW7core hW7inbox
      have hreach8 := HReachable.step hreach7 hn8
      have hs2 := replace_single hs1.1 (.confirming (some f.token) (c1, h2) k)
      have hstep8 := step_confirmed hs2.1 rfl G
      have heff8 : (fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G)).effects =
          [.commit ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k)).token
            { entry := holeEntry p h2 true, content := some f.token, closed := (c1, h2), gone := G }] := by
        simp only [fedWorld]; rw [hstep8]; simp [State.onConfirmed, hW7eff, hfe]
      have hans3 : ∀ q ∈ w.answered, q.token ≠ ({ R0 with cands := some C, batch := batch, gone := some G, found := some FD } :
          PageRec).token := hans0
      have hrec8 := record_app (w := fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G)) hW7ans hans3
      have hsame8 : Same w0 (fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G)) := hW7same.trans ⟨rfl, rfl, rfl⟩
      have hok : ({ fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G) with effects := [] } :
          HistoryWorld).closeOk { R0 with cands := some C, batch := batch, gone := some G, found := some FD } (c1, h2) = true := by
        have hrc' : ({ fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G) with effects := [] } :
          HistoryWorld).reconciles p = true := hrc5 _ (hsame8.trans ⟨rfl, rfl, rfl⟩)
        simp only [HistoryWorld.closeOk, Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq]
        refine ⟨⟨⟨⟨⟨by rw [hR0entry]; exact safeShape_hole p h2 true h1 htop', by rw [hR0b, hR0entry]⟩,
          by rw [hJR]; exact hxc1⟩, by rw [hJR]; exact Nat.le_refl _⟩, ?_⟩, hc1h⟩
        rw [hR0peer, hrc']
        simp only [Bool.not_true, Bool.false_or, List.all_eq_true, Bool.or_eq_true, Bool.not_eq_true',
          Bool.and_eq_true, List.contains_iff_mem, Option.isSome_some, and_true]
        intro c hc
        by_cases hin : inRange (c1, h2) c = true
        · right
          simp only [inRange, Bool.and_eq_true, decide_eq_true_eq] at hin
          exact hsafe.2.2 c hc hin.1 hin.2
        · left; simpa using hin
      have hhole8 : hs0 ∈ ((fedWorld W7 ((s.replace f (.reading (some f.token) (x, h2) k)).replace
            { f with token := s.token, stage := .reading (some f.token) (x, h2) k }
            (.confirming (some f.token) (c1, h2) k))
          (.confirmed (s.replace f (.reading (some f.token) (x, h2) k)).token G)).store p).holes := by
        rw [hsame8.store]; exact hhole
      obtain ⟨w', r', hlt⟩ := finish_commit (p := p) (i := h2)
        (r := { R0 with cands := some C, batch := batch, gone := some G, found := some FD }) hreach8 hsame8 heff8
        (by simp [hR0tok]) hrec8 (by rw [← hW7gaps] at hR0gaps; exact hR0gaps) (by simp [hR0entry, holeEntry]) hok hR0peer hp hhole8
        (by omega) (by omega) (by simp; omega) (by simp)
      exact ⟨w', run5.trans (.step rfl hn6 (.step rfl hn7 (.step rfl hn8 r'))), hlt⟩

/-! ### The theorem -/

theorem HQRun.core {w w' : HistoryWorld} (r : HQRun w w') (h : w.core.isSome = true) : w'.core.isSome = true := by
  induction r with
  | refl => exact h
  | step _ hn _ ih => exact ih (next_core hn h)

theorem synced_or_hole (w : HistoryWorld) :
    HistorySynced.b w = true ∨ ∃ p ∈ w.viewing, (w.store p).holes ≠ [] := by
  unfold HistorySynced.b
  by_cases h : ∀ p ∈ w.viewing, (w.store p).holes = []
  · left; simp only [List.all_eq_true, List.isEmpty_iff]; exact h
  · right
    exact Classical.byContradiction fun hn => h fun p hp => Classical.byContradiction fun hne => hn ⟨p, hp, hne⟩

theorem synced_aux : ∀ (n : Nat) (w : HistoryWorld), hV w < n → HReachable w → w.core.isSome = true →
    ∃ w', HQRun w w' ∧ HistorySynced.b w' = true
  | 0, _, hn, _, _ => absurd hn (Nat.not_lt_zero _)
  | n + 1, w, hn, h, hc => by
    obtain ⟨w1, r1, hset, hc1⟩ := hDrain (tfCount w + 1) w (Nat.lt_succ_self _) (drainW w + 1) (Nat.lt_succ_self _) h hc
    have h1 := r1.reachable h
    have hm1 := r1.measure h
    rcases synced_or_hole w1 with hs | ⟨p, hp, hne⟩
    · exact ⟨w1, r1, hs⟩
    · obtain ⟨s1, hcs1⟩ := Option.isSome_iff_exists.mp hc1
      have m := (hmInv_always h1).on s1 hcs1
      obtain ⟨hs0, hhole, hfh⟩ := firstHole_spec hne
      have P : Pre w1 w1 s1 := ⟨h1, hcs1, hset.1, hset.2.1, hset.2.2.1, hset.2.2.2.1, settled_running m hset,
        Same.refl w1⟩
      obtain ⟨w2, r2, St⟩ := phase1 P hp hfh
      obtain ⟨w3, r3, hlt⟩ := phase2 St hp hhole rfl
      have r := r1.trans (r2.trans r3)
      obtain ⟨w4, r4, hs4⟩ := synced_aux n w3 (by omega) (r.reachable h) (r.core hc)
      exact ⟨w4, r.trans r4, hs4⟩

/-- History's liveness (M5 Task 4, plan decision 6): from every reachable world whose core runs, quiescent steps
(performs, answers, confirmation answers, deliveries, timers and the host's wants) reach one where every viewed chat has
no hole. A gap, a failure, a deletion or a new message is not needed for it, and no view changes. -/
theorem history_synced_reachable {w : HistoryWorld} (h : HReachable w) (hc : w.core.isSome = true) :
    ∃ w', HQRun w w' ∧ HistorySynced.b w' = true :=
  synced_aux (hV w + 1) w (Nat.lt_succ_self _) h hc

end Model
