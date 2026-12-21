import Proofs.History.GhostsKept

/-!
Exactness per validated view (phase C4i): from every reachable history world whose core runs, quiescent steps reach one
where every view of a known chat that the app revalidates (`Space.validated`: the main history, a thread's own space,
every tag's but live locations', since C4j) stores exactly its server's ids in its space: no hole there, no unverified id of it, every
server id of it stored, and every stored id of it the server's or a history-clear top (`history_exact_reachable`).

The run is revalidation's (`history_revalidatedK_good`) with every owed id delivered too: a channel's difference still
owing an id leaves it unstored outside every hole. At its end G in every space gives the rest: an unstored server id
outside a space's holes lies above what the space proves, so above the anchor, where everything is stored or owed
(`ChatOk.above`), or, without an anchor, under a hole (`ConfOk`); a stored id the server lacks is unverified on a channel
(`HInv.ghosts`), which revalidation left none of, and on a confirming chat under a hole of every space but the main
history (`ghostsOk_always`) and outside the main history's agreement (`HMatch`).

The spaces the app does not revalidate (live locations', which have no search filter and are refetched while shown,
and a custom tag's) are outside it.
-/

namespace Model

open SyncCore SyncCore.History

/-- A view of chat `c`'s space `sp` stores exactly the server's ids of that space: no hole in it, none of its stored ids
unverified, every server id of it stored, and every stored id of it the server's or a history-clear top. -/
def ExactIn (w : HistoryWorld) (c : HChat) (sp : Space) : Prop :=
  (w.store c.peer).holesIn sp = [] ∧
  (∀ i ∈ (w.store c.peer).stored, sp ∈ w.spacesOf i → i ∉ (w.store c.peer).unverified) ∧
  (∀ i ∈ c.server, sp ∈ w.spacesOf i → i ∈ (w.store c.peer).stored) ∧
  (∀ i ∈ (w.store c.peer).stored, sp ∈ w.spacesOf i → i ∈ c.server ∨ (c.peer, i) ∈ w.cleared)

/-- Every validated view of a chat the world knows is exact (`ExactIn`); a view of a chat it does not know, a left
channel's, is excused, as `HistorySynced.bK` excuses its holes. -/
def HistoryExactIn (w : HistoryWorld) : Prop :=
  ∀ v ∈ validatedViewsK w, ∀ c, w.chat? v.1 = some c → ExactIn w c v.2

theorem HQRun.reachable {w w' : HistoryWorld} (r : HQRun w w') (h : HReachable w) : HReachable w' := by
  induction r with
  | refl => exact h
  | step _ hn _ ih => exact ih (HReachable.step h hn)

/-- An owed delivery takes its ids off the chat's owed list: it lowers `mu`. -/
theorem deliverOwed_mu_lt {w w' : HistoryWorld} {peer more : Nat} (hn : w.next (.deliverOwed peer more) = some w') :
    MLt (mu w') (mu w) := by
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
    refine mlt_mk2 (Nat.le_refl _) ?_
    refine owingN_lt rfl (fun d _ => ?_) hcm ?_
    · show (HistoryWorld.store _ d.peer).behind.length ≤ (w.store d.peer).behind.length
      rw [hst]; split
      · rename_i hdp
        rw [raised_behind, hb, hdp, hbr]; simp only [List.length_drop, List.length_cons]; omega
      · exact Nat.le_refl _
    · show (HistoryWorld.store _ c.peer).behind.length < (w.store c.peer).behind.length
      rw [hst, hcp]; simp only [ite_true]; rw [raised_behind, hb, hbr]
      simp only [List.length_drop, List.length_cons]; omega

/-- From a settled world with a chat still owed an id: its owed delivery, a quiescent step that lowers `mu` and leaves
the drain's facts (it writes only a store). -/
theorem owed_step {w : HistoryWorld} (h : HGood w) (hset : Settled w) {c : HChat} (hcm : c ∈ w.chats)
    (hne : (w.store c.peer).behind ≠ []) : ∃ w1, HPRun w w1 ∧ MLt (mu w1) (mu w) ∧ DrainOk w1 := by
  cases hbr : (w.store c.peer).behind with
  | nil => exact absurd hbr hne
  | cons b rest =>
    have hck := chat?_of_mem h.inv.nodup hcm
    let w1 := w.writeStore c.peer (({ w.store c.peer with behind := (b :: rest).drop 1 } : HStore).deliverAll
      w.spacesOf (((b :: rest).take 1).filter c.server.contains))
    have hn : w.next (.deliverOwed c.peer 0) = some w1 := by
      simp only [HistoryWorld.next, hck, Option.bind_some]
      split
      · rename_i hx; rw [hbr] at hx; cases hx
      · rename_i b' rest' hx; rw [hbr] at hx; cases hx; rfl
    refine ⟨w1, HPRun.single' rfl hn (fun i hx => by cases hx), deliverOwed_mu_lt hn, ?_⟩
    obtain ⟨he, _, hcf, hin, _⟩ := hset
    refine ⟨⟨hcf, fun e hx => ?_, fun x hx => ?_⟩, fun s hc f hf => ?_⟩
    · exact absurd hx (by show e ∉ w.effects; rw [he]; simp)
    · exact absurd hx (by show x ∉ w.inbox; rw [hin]; simp)
    · have m := (HGood.hm h).on s hc
      rw [settled_running m ⟨he, ‹_›, hcf, hin, ‹_›⟩] at hf
      cases hf

/-- From a settled world: every owed id delivered, a round (a hole's fill or a revalidation) at a time, each lowering
the pair (`mu`, `vV`) with the orderly drain after it. `revalidated_settled`'s run with the owed deliveries first. -/
theorem exact_settled (M : M6) : ∀ (w : HistoryWorld), mu w = M → ∀ (b : Nat), vV w < b →
    HGood w → Settled w → w.core.isSome = true →
    ∃ w', HQRun w w' ∧ RevalidatedK w' ∧ ∀ c ∈ w'.chats, (w'.store c.peer).behind = [] := by
  induction M using WellFounded.induction mlt_wf with
  | _ M ihM =>
    intro w hM b hb h hset hc
    induction b generalizing w with
    | zero => exact absurd hb (Nat.not_lt_zero _)
    | succ b ihb =>
      obtain ⟨s1, hcs1⟩ := Option.isSome_iff_exists.mp hc
      have m := (HGood.hm h).on s1 hcs1
      have P : Pre w w s1 := ⟨h, hcs1, hset.1, hset.2.1, hset.2.2.1, hset.2.2.2.1, settled_running m hset,
        Same.refl w⟩
      have next : ∀ w3, HPRun w w3 → (MLt (mu w3) (mu w) ∨ (mu w3 = mu w ∧ vV w3 < vV w)) → DrainOk w3 →
          ∃ w', HQRun w w' ∧ RevalidatedK w' ∧ ∀ c ∈ w'.chats, (w'.store c.peer).behind = [] := by
        intro w3 r3 hl3 hq3
        have h3 := r3.good h
        obtain ⟨w4, r4, hset4, hc4⟩ := hDrainO (tfCount w3 + 1) w3 (Nat.lt_succ_self _) (drainW w3 + 1)
          (Nat.lt_succ_self _) h3 (r3.core hc) hq3
        have r := r3.trans r4
        have h4 := r.good h
        rcases lex_comb2 (r4.lex h3) hl3 with hlt | ⟨heq, hv⟩
        · obtain ⟨w5, r5, hs5⟩ := ihM (mu w4) (by rw [← hM]; exact hlt) w4 rfl (vV w4 + 1) (Nat.lt_succ_self _)
            h4 hset4 hc4
          exact ⟨w5, r.toQ.trans r5, hs5⟩
        · obtain ⟨w5, r5, hs5⟩ := ihb w4 (by rw [heq, hM]) (by omega) h4 hset4 hc4
          exact ⟨w5, r.toQ.trans r5, hs5⟩
      by_cases hown : ∃ c ∈ w.chats, (w.store c.peer).behind ≠ []
      · obtain ⟨c, hcm, hne⟩ := hown
        obtain ⟨w1, r1, hlt, hq1⟩ := owed_step h hset hcm hne
        exact next w1 r1 (Or.inl hlt) hq1
      have hown' : ∀ c ∈ w.chats, (w.store c.peer).behind = [] := fun c hcm =>
        Classical.byContradiction fun hne => hown ⟨c, hcm, hne⟩
      rcases synced_or_hole w with hs | ⟨⟨p, sp⟩, hp, hpk, hne⟩
      · by_cases hv : ∃ v ∈ validatedViewsK w, (w.store v.1).toValidateIn w.spacesOf v.2 ≠ []
        · obtain ⟨⟨p, sp⟩, hp, hne⟩ := hv
          obtain ⟨e, hve⟩ := validationEntryIn_some hne
          obtain ⟨hi, lo, rfl, hhi, hle, hlo, htop⟩ := validationEntryIn_spec hve
          obtain ⟨w2, r2, St⟩ := phaseV1 P hp hve
          obtain ⟨w3, r3, hl3, hq3⟩ := phaseV2 St
            (by rw [validatedViewsK_congr St.same.viewing St.same.chats]; exact hp)
            (by rw [St.same.store, funext (spacesOf_congr St.same.spaces)]; exact hhi)
            (by omega) htop
          exact next w3 (r2.trans r3) (lex_comb (r2.lex h) hl3) hq3
        · refine ⟨w, .refl w, ⟨hs, fun v hv' => ?_⟩, hown'⟩
          exact Classical.byContradiction fun hne => hv ⟨v, hv', hne⟩
      · obtain ⟨hs0, hhole, hfh⟩ := firstHole_spec hne
        obtain ⟨w2, r2, St⟩ := phase1 P hp hfh
        obtain ⟨w3, r3, hlt, hq3⟩ := phase2 St hp hpk hhole rfl
        exact next w3 (r2.trans r3) (Or.inl (hlt.trans_le (r2.measure h).1)) hq3

/-- At a reachable world with nothing left to fill or revalidate in a view of a known chat and nothing owed, every
validated view of a known chat is exact. -/
theorem exactIn_of {w : HistoryWorld} (h : HReachable w) (hR : RevalidatedK w)
    (hb : ∀ c ∈ w.chats, (w.store c.peer).behind = []) : HistoryExactIn w := by
  rintro ⟨p, sp⟩ hv c hck
  obtain ⟨hview, -, -⟩ := mem_validatedViewsK.mp hv
  obtain ⟨hcm, hcp⟩ := chat?_mem hck
  subst hcp
  have hinv := hInvAll_always h
  have hi := hinv.1
  have ha := hinv.2.2
  have hsp := spacesOk_always h c hcm
  have hgh := ghostsOk_always h c hcm
  have hcl := h.cleared
  have hok := ha.chat c hcm
  have hholes : (w.store c.peer).holesIn sp = [] := by
    have := List.all_eq_true.mp hR.1 (c.peer, sp) hview
    simp only [hck, Option.isNone_some, Bool.false_or, List.isEmpty_iff] at this
    exact this
  have nohole : ∀ i, ¬ (w.store c.peer).holeIn sp i := fun i ⟨x, hx, _⟩ => by rw [hholes] at hx; cases hx
  have hval := hR.2 (c.peer, sp) hv
  have hnb : ∀ i, i ∉ (w.store c.peer).behind := fun i hx => by rw [hb c hcm] at hx; cases hx
  have hncl : ∀ i, (c.peer, i) ∉ w.cleared := fun i hx => by rw [hcl] at hx; cases hx
  have hunv : ∀ i ∈ (w.store c.peer).stored, sp ∈ w.spacesOf i → i ∉ (w.store c.peer).unverified :=
    fun i hs hspi hu => by
      have hin : i ∈ (w.store c.peer).toValidateIn w.spacesOf sp := by
        simp only [HStore.toValidateIn, List.mem_filter, Bool.and_eq_true, List.contains_iff_mem, decide_eq_true_eq,
          Bool.not_eq_true']
        refine ⟨hs, ⟨⟨⟨⟨hu, hspi⟩, ?_⟩, (hgh.1 i hs).1⟩, (hgh.1 i hs).2⟩⟩
        cases hh : (w.store c.peer).inHoleIn sp i
        · rfl
        · exact absurd ((inHoleIn_iff _ _ _).mp hh) (nohole i)
      rw [hval] at hin; cases hin
  have mainHole : sp = Space.main → ∀ i, ¬ (w.store c.peer).hole i := fun hm i ⟨x, hx, _⟩ => by
    rw [← holesIn_main, ← hm, hholes] at hx; cases hx
  refine ⟨hholes, hunv, fun i hs hspi => Classical.byContradiction fun hns => ?_, fun i hs hspi => ?_⟩
  · by_cases hm : sp = Space.main
    · exact hns ((hi.agrees c hcm i (mainHole hm i) (fun hu => hns (ha.unverified _ i hu)) (hnb i) (hncl i)).mp hs)
    · cases hsy : (w.store c.peer).synced with
      | none => exact nohole i (hsp.conf hsy sp hm i hs hspi hns (hnb i))
      | some a =>
        have hlt := hsp.p sp hm i hs hspi hns (nohole i)
        have hanc : (w.store c.peer).anchor ≤ (w.store c.peer).provenIn w.spacesOf sp := by
          unfold HStore.provenIn; omega
        have ha' : (w.store c.peer).anchor = a := by simp [HStore.anchor, hsy]
        rcases hok.above a hsy i hs (by omega) with h' | h'
        · exact hns h'
        · exact hnb i h'
  · by_cases hsv : i ∈ c.server
    · exact Or.inl hsv
    by_cases hrc : c.reconciles = true
    · by_cases hm : sp = Space.main
      · exact Or.inl ((hi.agrees c hcm i (mainHole hm i) (hunv i hs hspi) (hnb i) (hncl i)).mpr hs)
      · exact absurd ((hgh.2 hrc).2 i hs hsv (hunv i hs hspi) sp hm hspi) (nohole i)
    · exact absurd (hi.ghosts c hcm (by simpa using hrc) i hs hsv) (hunv i hs hspi)

/-- Exactness per validated view (phase C4i): from every reachable history world whose core runs, quiescent steps reach
one where every view of a known chat in a space the app revalidates stores exactly the server's ids of that space: no
hole in it, no unverified id of it, every server id of it stored, and every stored id of it the server's or a
history-clear top. -/
theorem history_exact_reachable {w : HistoryWorld} (h : HReachable w) (hc : w.core.isSome = true) :
    ∃ w', HQRun w w' ∧ HistoryExactIn w' := by
  have hg := hGood_always h
  obtain ⟨w1, r1, hset, hc1⟩ := hDrain (tfCount w + 1) w (Nat.lt_succ_self _) (drainW w + 1) (Nat.lt_succ_self _) hg hc
  obtain ⟨w', r', hR, hb⟩ := exact_settled (mu w1) w1 rfl (vV w1 + 1) (Nat.lt_succ_self _) (r1.good hg) hset hc1
  have r := r1.trans r'
  exact ⟨w', r, exactIn_of (r.reachable h) hR hb⟩

end Model
