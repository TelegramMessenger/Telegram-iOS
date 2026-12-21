import Proofs.One.HistRetag
import Proofs.One.SpKept

/-!
P outside the main history kept by history's own moves in the one world (phase C4k): a commit (a revalidation, a stale
close, a fresh close of the main history or of another space), a dialog's top, a space seeded and a retag, each over
one chat of the projection, read against its log (`ChatCtx`) and its page record (`RecG`) as the standalone world's
`SpacesOk.writeFresh`, `writeStale`, `writeValidate` read the world's records.
-/

namespace Proofs

open Model SyncCore SyncCore.History

/-- A re-hole of nothing but the closed range is no re-hole. -/
theorem reholeAfter_self (s : HStore) (sp : Space) (ch : Bool) (c : Nat × Nat) : s.reholeAfter sp ch c c [] = s := by
  unfold HStore.reholeAfter; cases ch <;> simp

/-- More holes in a store alike in its stored ids, anchor and fill marks: P and the marks stay. -/
theorem SpOk.wider {m : Nat → List Space} {S : List Nat} {s t : HStore} (h : SpOk m S s) (hst : t.stored = s.stored)
    (hsy : t.synced = s.synced) (hmk : t.marks = s.marks) (hh : ∀ sp i, s.holeIn sp i → t.holeIn sp i) :
    SpOk m S t := by
  have hpr : ∀ sp, t.provenIn m sp = s.provenIn m sp := fun sp => by
    simp only [HStore.provenIn, HStore.newestIn, HStore.anchor, hst, hsy, markIn_of_marks hmk]
  have hmo : ∀ th, t.markOf th = s.markOf th := fun th => by simp [HStore.markOf, hmk]
  refine ⟨fun sp hsp i hi hm hs hn => ?_, fun th => ?_⟩
  · rw [hpr]; exact h.p sp hsp i hi hm (hst ▸ hs) (fun h' => hn (hh sp i h'))
  · rw [hmo, hst]; exact h.marks th

/-- G's main-history clause: a server id neither stored nor under a main hole lies above every stored id. -/
theorem ChatG.above_stored {log : List LogEntry} {cur mine cl : Nat → Prop} {P : Nat} {h : HStore}
    (g : ChatG log cur mine cl P h) {i : Nat} (hc : cur i) (hs : i ∉ h.stored) (hh : ¬ h.hole i) :
    ∀ j ∈ h.stored, j < i := by
  by_cases hm : MadeBy log P i
  · rcases g.made i hc hm with h1 | h1
    · exact absurd h1 hs
    · exact absurd h1 hh
  · rcases g.later i hc hm with h1 | h1 | ⟨h2, _⟩
    · exact absurd h1 hs
    · exact absurd h1 hh
    · exact h2

section
variable {v : World} {o : OneHistory} {r : RStore} {c : OneChat} {log : List LogEntry} {cur mine cl : Nat → Prop}
  {P : Nat} {conf : Bool}

/-- What a commit writes of a chat of the projection keeps P outside the main history and the fill marks. -/
theorem commit_sp (x : ChatCtx v o r c log cur mine cl P conf) (hc : c ∈ oneChats r v.server) {w : HistoryWorld}
    (hst : w.store c.chat.peer = c.history)
    (hdel : ∀ i, w.deleted.contains (c.chat.peer, i) = true ↔
      (c.chat.peer, i) ∈ o.heard ∧ i ∉ c.history.stored ∧ i ∉ c.chat.server)
    (hrcw : w.reconciles c.chat.peer = c.chat.reconciles) (hg : w.gaps = 1) (hm : w.spacesOf = r.spacesOf)
    {a : PageRec} (ha : a ∈ o.world.answered) (hk : a.entry.key.peer = c.chat.peer)
    (R : RecG log cur mine cl (OneHistory.Heard o c.peer) P (nextIdOf log) conf c.history r.spacesOf a)
    {closed : Nat × Nat} {X : HStore} (K : CommitKind w a closed X)
    (sp : SpOk r.spacesOf c.chat.server c.history) : SpOk r.spacesOf c.chat.server X.raised := by
  obtain ⟨G', _⟩ := commit_chat x hc hst hdel hrcw hg ha hk R K
  have hheard : ∀ j, OneHistory.Heard o c.peer j ↔ (c.chat.peer, j) ∈ o.heard := by
    intro j; rw [oneChat_key hc]; rfl
  have hpg : ∀ j, j ∈ commitPage w a ↔ j ∈ a.ids ∧ ¬ (OneHistory.Heard o c.peer j ∧ j ∉ c.history.stored ∧ ¬ cur j) := by
    intro j
    simp only [commitPage, List.mem_filter, Bool.not_eq_true', hk]
    rw [hheard, ← x.srv]
    constructor
    · rintro ⟨h1, h2⟩
      refine ⟨h1, fun h3 => ?_⟩
      rw [(hdel j).mpr h3] at h2; cases h2
    · rintro ⟨h1, h2⟩
      refine ⟨h1, ?_⟩
      cases h4 : w.deleted.contains (c.chat.peer, j)
      · rfl
      · exact absurd ((hdel j).mp h4) h2
  have hreal : ∀ i ∈ c.chat.server, 1 ≤ i ∧ i ≤ topId := fun i hi =>
    x.L.real i (x.L.curMade i ((x.srv i).mp hi)).2
  have hpos : ∀ i ∈ c.chat.server, 0 < i := fun i hi => (hreal i hi).1
  have htop : ∀ i ∈ c.chat.server, i ≤ topId := fun i hi => (hreal i hi).2
  have hstore : w.store a.entry.key.peer = c.history := by rw [hk, hst]
  have hinpage : ∀ i ∈ c.chat.server, i ∈ a.ids → i ∈ commitPage w a := fun i hi hid =>
    (hpg i).mpr ⟨hid, fun h' => h'.2.2 ((x.srv i).mp hi)⟩
  have hwin : PageRec.Shaped a → ∀ i ∈ c.chat.server, a.entry.sp ∈ w.spacesOf i → i < a.next →
      a.justified.1 ≤ i → i ≤ a.justified.2 → i ∈ a.ids := fun hsh i hi hsp1 hlt h1 h2 =>
    R.window hsh i ((x.srv i).mp hi) (hm ▸ hsp1) (by simp only [inRange, Bool.and_eq_true, decide_eq_true_eq]; omega) hlt
  have hinJ : PageRec.Shaped a → ∀ j ∈ a.ids, a.justified.1 ≤ j ∧ j ≤ a.justified.2 := fun hsh j hj => by
    have := R.inJust hsh j hj; simpa [inRange] using this
  have hr1 : ∀ {Y : HStore}, ChatG log cur mine cl P Y → ∀ i ∈ c.chat.server, i ≤ Y.anchor → i ∈ Y.stored ∨ Y.hole i :=
    fun g i hi hle => g.r1 ((x.srv i).mp hi) (hpos i hi) hle
  have hgp : ∀ {Y : HStore}, ChatG log cur mine cl P Y → ∀ i ∈ c.chat.server, i ∉ Y.stored → ¬ Y.hole i →
      ∀ j ∈ Y.stored, j < i := fun g i hi hs hh => g.above_stored ((x.srv i).mp hi) hs hh
  rw [← hm] at sp ⊢
  cases K with
  | validate hg1 =>
    rw [hg] at hg1
    rw [hstore] at G' ⊢
    have hgone : ∀ i ∈ c.chat.server, i ∉ a.gone.getD [] := fun i hi hgo => by
      cases hgo' : a.gone with
      | none => rw [hgo'] at hgo; cases hgo
      | some g' => rw [hgo'] at hgo; exact R.gone hg1 g' hgo' i hgo ((x.srv i).mp hi)
    have hme := validateStoreAll_mainEq w.spacesOf c.history (commitPage w a) (a.gone.getD []) (commitFound w a)
    have hXst : ∀ j, j ∈ (validateStoreAll w.spacesOf c.history (commitPage w a) (a.gone.getD [])
        (commitFound w a)).raised.stored ↔ (j ∈ c.history.stored ∧ j ∉ a.gone.getD []) ∨
          (j ∈ commitPage w a ∧ j ∉ c.history.stored) := fun j => by
      rw [raised_stored, hme.stored]; simp [validateStore]
    exact ⟨POther.validate sp.p hpos htop _ _ _ hgone (hr1 G'),
      MarkOk.step sp.marks (by simp) (fun i hi1 h'' => (hXst i).mpr (Or.inl ⟨h'', hgone i hi1⟩))
        (fun i h' => Or.inl h')⟩
  | stale hg1 hok =>
    obtain ⟨_, hsafe, hbnd, hJ1, hJ2, hnx, _⟩ := staleCloseOk_facts hok
    have hsh0 : PageRec.Shaped a := ⟨hsafe, hbnd⟩
    rw [hstore] at G' ⊢
    have hgone : ∀ i ∈ c.chat.server, i ∉ ([] : List Nat) := fun i _ h' => by cases h'
    by_cases hspm : a.entry.sp = Space.main
    · have hX5 := fillToTop_cases w a (commitPage w a)
        (staleStoreIn w.spacesOf a.entry.sp (!w.reconciles a.entry.key.peer) c.history (commitPage w a)
          (commitPage w a) a.ids closed a.newest)
      rw [hspm] at hX5 G' ⊢
      have hsh := staleMain_shape w.spacesOf (!w.reconciles a.entry.key.peer) c.history (commitPage w a)
        (commitPage w a) a.ids closed a.newest
      have post := commitMain_post hsh hX5
      refine ⟨POther.commitMain (spacesShape w) sp.p hpos htop hsh hX5 hgone (fun i hi1 hs j hj h1 h2 => ?_)
          (hr1 G') (hgp G'),
        MarkOk.commit sp.marks post.1 hgone (fun t ht htS => hinpage t htS ht)
          (fun th => Or.inl (by unfold HStore.markOf; rw [post.2.1]))⟩
      have hjr := ((hpg j).mp hj).1
      exact hinpage i hi1 (hwin hsh0 i hi1 (by rw [hspm]; exact spacesOf_main w i)
        (by have := R.below j hjr; omega) (by omega) (by have := (hinJ hsh0 j hjr).2; omega))
    · rw [fillToTop_other w hspm] at G' ⊢
      have hsh := staleOther_shape w.spacesOf hspm (!w.reconciles a.entry.key.peer) c.history (commitPage w a)
        (commitPage w a) a.ids closed a.newest
      have post := commitOther_post hsh
      refine ⟨POther.commitOther (B := fun _ => False) (spacesShape w) (threadTagSub w) sp.p sp.marks hpos htop hspm
          hsh hgone (fun j hj => ((hpg j).mp hj).1) (J := a.justified) hJ1
          (fun j hj => (hinJ hsh0 j ((hpg j).mp hj).1).1) (fun i hi1 hspi _ j hj h1 h2 => ?_)
          (fun i hi1 hspi _ h1 h2 => ?_) R.below R.newest (fun _ _ _ h => h.elim) (hr1 G'),
        MarkOk.commit sp.marks post.1 hgone (fun t ht htS => hinpage t htS ht) post.2.2.1⟩
      · have hjr := ((hpg j).mp hj).1
        exact hinpage i hi1 (hwin hsh0 i hi1 hspi (by have := R.below j hjr; omega) (by omega)
          (by have := (hinJ hsh0 j hjr).2; omega))
      · exact Or.inl (hinpage i hi1 (hwin hsh0 i hi1 hspi (by omega) (by omega) (by omega)))
  | fresh hg1 hok =>
    rw [hg] at hg1
    obtain ⟨hsafe, hbnd, hJ1, hJ2, _, _⟩ := closeOk_facts hok
    have hsh0 : PageRec.Shaped a := ⟨hsafe, hbnd⟩
    have hgone : ∀ i ∈ c.chat.server, i ∉ a.gone.getD [] := fun i hi hgo => by
      cases hgo' : a.gone with
      | none => rw [hgo'] at hgo; cases hgo
      | some g' => rw [hgo'] at hgo; exact R.gone hg1 g' hgo' i hgo ((x.srv i).mp hi)
    rw [hstore] at G' ⊢
    -- the store without its re-holes first: the re-holes only add holes
    have hwd := commit_rehole_wider w a (commitPage w a) w.spacesOf c.history (a.gone.getD []) a.ids closed a.newest
    refine SpOk.wider (s := (w.fillToTop a (commitPage w a) (commitStoreIn w.spacesOf a.entry.sp
      (!w.reconciles a.entry.key.peer) c.history (commitPage w a) (a.gone.getD []) a.ids closed a.newest)).raised)
      ?_ hwd.stored hwd.synced (by simp) (fun x' i h' => commit_rehole_holeIn _ _ _ _ _ _ _ x' i h')
    by_cases hspm : a.entry.sp = Space.main
    · have G0 := commit_freshG x hc hdel hrcw hk R hg1 hok hspm closed
      rw [reholeAfter_self] at G0
      have hX5 := fillToTop_cases w a (commitPage w a)
        (commitStoreIn w.spacesOf a.entry.sp (!w.reconciles a.entry.key.peer) c.history (commitPage w a)
          (a.gone.getD []) a.ids closed a.newest)
      rw [hspm] at hX5 ⊢
      have hsh := commitMain_shape w.spacesOf (!w.reconciles a.entry.key.peer) c.history (commitPage w a)
        (a.gone.getD []) a.ids closed a.newest
      have post := commitMain_post hsh hX5
      refine ⟨POther.commitMain (spacesShape w) sp.p hpos htop hsh hX5 hgone (fun i hi1 hs j hj h1 h2 => ?_)
          (hr1 G0) (hgp G0),
        MarkOk.commit sp.marks post.1 hgone (fun t ht htS => hinpage t htS ht)
          (fun th => Or.inl (by unfold HStore.markOf; rw [post.2.1]))⟩
      have hjr := ((hpg j).mp hj).1
      exact hinpage i hi1 (hwin hsh0 i hi1 (by rw [hspm]; exact spacesOf_main w i)
        (by have := R.below j hjr; omega) (by omega) (by have := (hinJ hsh0 j hjr).2; omega))
    · have E := (MainEq.fillToTop (reholeAfter_mainEq_of_ne (commitStoreIn w.spacesOf a.entry.sp
        (!w.reconciles a.entry.key.peer) c.history (commitPage w a) (a.gone.getD []) a.ids closed a.newest) hspm
        (!w.reconciles a.entry.key.peer) a.justified closed []) w a (commitPage w a)).raised
      have G0 := ChatOk.congr G' E.symm
      rw [fillToTop_other w hspm] at G0 ⊢
      have hsh := commitOther_shape w.spacesOf hspm (!w.reconciles a.entry.key.peer) c.history (commitPage w a)
        (a.gone.getD []) a.ids closed a.newest
      have post := commitOther_post hsh
      refine ⟨POther.commitOther (B := fun i => ¬ MadeBy log P i) (spacesShape w) (threadTagSub w) sp.p sp.marks hpos
          htop hspm hsh hgone (fun j hj => ((hpg j).mp hj).1) (J := a.justified) hJ1
          (fun j hj => (hinJ hsh0 j ((hpg j).mp hj).1).1) (fun i hi1 hspi _ j hj h1 h2 => ?_)
          (fun i hi1 hspi hs h1 h2 => ?_) R.below R.newest
          (fun b hsy hb _ => x.g.top b hsy ((x.srv b).mp hb)) (hr1 G0),
        MarkOk.commit sp.marks post.1 hgone (fun t ht htS => hinpage t htS ht) post.2.2.1⟩
      · have hjr := ((hpg j).mp hj).1
        exact hinpage i hi1 (hwin hsh0 i hi1 hspi (by have := R.below j hjr; omega) (by omega)
          (by have := (hinJ hsh0 j hjr).2; omega))
      · by_cases hlt : i < a.next
        · exact Or.inl (hinpage i hi1 (hwin hsh0 i hi1 hspi hlt (by omega) (by omega)))
        · exact Or.inr ⟨by omega, fun hmP => hs (R.after hg1 i ((x.srv i).mp hi1) (by omega) hmP)⟩

end

/-! ### A dialog's top, a space seeded, a retag, over one chat -/

section
variable {m m' : Nat → List Space} {S : List Nat} {h : HStore}

/-- No server id: nothing to say. -/
theorem spOk_nil : SpOk m [] h :=
  ⟨fun _ _ i hi => absurd hi (List.not_mem_nil), fun _ => .inr (.inr List.not_mem_nil)⟩

/-- A map alike on the chat's server ids and stored ids. -/
theorem SpOk.congr (sp : SpOk m S h) (hm : ∀ i, i ∈ S ∨ i ∈ h.stored → m' i = m i) : SpOk m' S h :=
  ⟨fun sp' hsp i hiS hspi hs hh => by
      rw [provenIn_congr (fun j hj => hm j (Or.inr hj))]
      exact sp.p sp' hsp i hiS (hm i (Or.inl hiS) ▸ hspi) hs hh,
   sp.marks⟩

/-- A dialog's top, the chat's newest server id (`dialogTopAll`), given R1 after it. -/
theorem SpOk.dialogTop (hshape : SpacesShape m) (sp : SpOk m S h) {cf ns : Bool} {top : Nat}
    (htop : listMax S = some top) (hpos : ∀ i ∈ S, 0 < i) (htopI : ∀ i ∈ S, i ≤ topId)
    (hFr1 : ∀ i ∈ S, i ≤ (h.dialogTopAll m cf ns top).raised.anchor →
      i ∈ (h.dialogTopAll m cf ns top).raised.stored ∨ (h.dialogTopAll m cf ns top).raised.hole i) :
    SpOk m S (h.dialogTopAll m cf ns top).raised := by
  have hme := dialogTopAll_mainEq h m cf ns top
  obtain ⟨hXs, _, _, _, _⟩ := dialogTopMain_facts h cf ns top
  have hYs : ∀ j, j ∈ (h.dialogTopAll m cf ns top).stored ↔ j ∈ h.stored ∨ j = top := fun j => by
    rw [hme.stored]; exact hXs j
  have hge : ∀ i ∈ S, i ≤ top := listMax_ge htop
  refine ⟨POther.raisedOf hpos hFr1 ?_, MarkOk.step sp.marks (by simp)
      (fun i _ h'' => by rw [raised_stored]; exact (hYs i).mpr (Or.inl h'')) (fun i h' => Or.inl h')⟩
  intro sp' hsp i hiS hspi hs hh
  obtain ⟨o1, o2, o3⟩ := dialogTopAll_other h m cf ns top hsp
  have hit : i ≠ top := fun e => hs ((hYs i).mpr (Or.inr e))
  have hlt : i < top := Nat.lt_of_le_of_ne (hge i hiS) hit
  have hs0 : i ∉ h.stored := fun h' => hs ((hYs i).mpr (Or.inl h'))
  have hh0 : ¬ h.holeIn sp' i := fun h' => hh (o1 i hlt h')
  have hp := (provenIn_lt_iff (hpos i hiS)).mp (sp.p sp' hsp i hiS hspi hs0 hh0)
  refine ⟨fun j hj hjs => ?_, ?_, ?_⟩
  · rcases (hYs j).mp hj with hj | hj
    · exact hp.1 j hj hjs
    · subst hj
      by_cases htS : j ∈ h.stored
      · exact hp.1 _ htS hjs
      · exact absurd (o2 htS hjs i (by have := hp.2.1; omega) (by omega) (htopI i hiS)) hh
  · rw [hme.anchor]
    rcases dialogTopMain_synced_cases h cf ns top with hy | ⟨hy, hne⟩
    · have := hp.2.1
      simp only [HStore.anchor, hy] at this ⊢; exact this
    · exfalso
      apply hh
      refine o3 (by rw [hme.synced]; exact hy) hne i (by have := hp.2.1; omega) (by omega) (htopI i hiS)
        (hpos i hiS) ?_
      rcases hshape i sp' hspi with h0 | h0 | ⟨th, rfl⟩ | ⟨th, hth⟩
      · exact absurd h0 hsp
      · exact Or.inl h0
      · exact Or.inr (Or.inl ⟨th, rfl, by have := hp.2.2; rw [markIn_thread] at this; exact this⟩)
      · exact Or.inr (Or.inr ⟨th, hth⟩)
  · rw [markIn_of_marks (dialogTopAll_marks _ _ _ _ _) sp']; exact hp.2.2

/-- A space seeded (`seedIn`): one hole over every id of a space no store touched. -/
theorem SpOk.seedIn (sp : SpOk m S h) (x : Space) : SpOk m S (h.seedIn x) := by
  have hme := seedIn_mainEq h x
  have hmk := seedIn_marks h x
  have hpv : ∀ sp', (h.seedIn x).provenIn m sp' = h.provenIn m sp' := fun sp' => by
    simp only [HStore.provenIn, HStore.newestIn, HStore.anchor, hme.stored, hme.synced, markIn_of_marks hmk sp']
  refine ⟨fun sp' hsp' i hi hspi hs hh => ?_, MarkOk.step sp.marks hmk (fun i _ h' => by rw [hme.stored]; exact h')
    (fun i h' => Or.inl h')⟩
  rw [hpv]
  exact sp.p sp' hsp' i hi hspi (by rwa [hme.stored] at hs) (fun h' => hh ((holeIn_seedIn h x sp' i).mpr h'))

/-- A retag of a stored id (`joinSpaces`): the map changes at the id alone, R2 in each space it joins. -/
theorem SpOk.retag (sp : SpOk m S h) (hpos : ∀ i ∈ S, 0 < i) (htop : ∀ i ∈ S, i ≤ topId) {id : Nat}
    (hid : id ∈ h.stored) (hm : ∀ i, i ≠ id → m' i = m i) {joined : List Space}
    (hjoin : ∀ sp ∈ m' id, sp ∉ m id → sp ∈ joined) (hme : MainEq (h.joinSpaces id joined) h)
    (hr1 : ∀ i ∈ S, i ≤ (h.joinSpaces id joined).raised.anchor →
      i ∈ (h.joinSpaces id joined).raised.stored ∨ (h.joinSpaces id joined).raised.hole i) :
    SpOk m' S (h.joinSpaces id joined).raised :=
  ⟨POther.retag sp.p hpos htop hid hm hjoin hme hr1,
    MarkOk.step sp.marks (by simp [HStore.joinSpaces]) (fun i _ h'' => by rw [raised_stored, hme.stored]; exact h'')
      (fun i h' => Or.inl h')⟩

end

end Proofs
