import Proofs.One.PageRecord

/-!
The account's commits and the page records of its chats (phase C4b.3b-2): an account plan's commit, the app's or the
extension's, is each chat's `Moves`, heard what the plan's updates delete.
-/

namespace Proofs

open Model SyncCore SyncCore.Account
open SyncCore.History (topId)

/-- The finer store from `r` at pts `P` to `r'` at `Q`, as every account chat's records meet it, the ids `D` heard. -/
def AcctMoves (s : Server) (r r' : RStore) (P Q : Nat) (D : List Nat) : Prop :=
  ∀ p, (∀ cl, Moves s.accountLog (AcctCur s p) (AcctMine s p) cl (fun _ => False) (· ∈ D) P Q
    (r.chat p).history (r'.chat p).history) ∧ Outs s.accountLog (AcctMine s p) P Q (r.chat p).history (r'.chat p).history D

theorem acctMoves_congr {s : Server} {r r₁ r₂ : RStore} {P Q : Nat} {D : List Nat}
    (hc : ∀ p, (r₂.chat p).history = (r₁.chat p).history) (m : AcctMoves s r r₁ P Q D) : AcctMoves s r r₂ P Q D :=
  fun p => by rw [hc p]; exact m p

theorem acctMoves_refl {s : Server} {r r' : RStore} {P : Nat} (hc : ∀ p, (r'.chat p).history = (r.chat p).history)
    : AcctMoves s r r' P P [] := fun p => by rw [hc p]; exact ⟨fun _ => Moves.refl fun _ h => h.elim, Outs.refl⟩

/-- A pushed run, entry by entry. -/
theorem acctMoves_run {shape : Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    {r : RStore} {F P : Nat} (g₀ : AcctG s r F P) :
    ∀ (l : List (Spanned Unit)), (∀ x ∈ l, GenuineSpanned s x) → ∀ run : Run Unit,
      AcctG s (run.collected.toList.foldl RStore.applyAccountUpdate r) F run.value →
      AcctMoves s r (run.collected.toList.foldl RStore.applyAccountUpdate r) P run.value (run.collected.toList.flatMap delIds) →
      AcctMoves s r ((l.foldl Run.ptsStep run).collected.toList.foldl RStore.applyAccountUpdate r) P
        (l.foldl Run.ptsStep run).value ((l.foldl Run.ptsStep run).collected.toList.flatMap delIds)
  | [], _, _, _, m => m
  | x :: rest, hl, run, g, m => by
    simp only [List.foldl_cons]
    obtain ⟨e, he, hspan, hup⟩ := hl x (List.mem_cons_self ..)
    have both : AcctG s ((Run.ptsStep run x).collected.toList.foldl RStore.applyAccountUpdate r) F (Run.ptsStep run x).value ∧
        AcctMoves s r ((Run.ptsStep run x).collected.toList.foldl RStore.applyAccountUpdate r) P (Run.ptsStep run x).value
          ((Run.ptsStep run x).collected.toList.flatMap delIds) := by
      unfold Run.ptsStep
      rw [hspan, hup]
      match hcl : classify run.value run.afterHole ⟨e.pts, e.ptsCount⟩ with
      | .alreadyApplied =>
        simp only [keptWhenApplied, update_not_webPage, Bool.false_eq_true, ↓reduceIte, Array.append_empty]
        exact ⟨g, m⟩
      | .apply =>
        have happly := classify_apply_spec hcl
        simp only [Run.applySpan, Option.toArray_some, Array.toList_append, List.foldl_append, List.foldl_cons,
          List.foldl_nil, List.flatMap_append, List.flatMap_cons, List.flatMap_nil, List.append_nil]
        refine ⟨acctG_entry h fit g he happly, fun p => ?_⟩
        have W := acct_entry_writes h fit (run.collected.toList.foldl RStore.applyAccountUpdate r) he happly p
        have N := fun cl => Moves.writes (cl := cl) (heard := (· ∈ run.collected.toList.flatMap delIds))
          (heard' := (· ∈ run.collected.toList.flatMap delIds ++ delIds e.update))
          (fun i hi => (g p).1.known i hi) (chatLog_account h fit p) W (fun i hi => List.mem_append_left _ hi)
          fun i hi => List.mem_append_right _ hi
        exact ⟨fun cl => ((m p).1 cl).trans (N cl), Outs.trans (chatLog_account h fit p) (m p).2 W.outs⟩
      | .gap => exact ⟨g, m⟩
    exact acctMoves_run h fit g₀ rest (fun y hy => hl y (List.mem_cons_of_mem _ hy)) _ both.1 both.2

theorem acctMoves_batch {shape : Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog) {r : RStore}
    {F : Nat} {st : AccountState} {gs : Array (UpdateGroup Unit)} {src : Array Unit} (hg : Genuine s gs)
    (g : AcctG s r F st.pts) : AcctMoves s r (r.commitAccount (batchPlan st gs src)) st.pts (ptsRun st gs).value
      ((batchPlan st gs src).updates.toList.flatMap delIds) := by
  have hrun := acctMoves_run h fit g (ptsSpans gs) (ptsSpans_genuine hg) (Run.start st.pts st.date) g
    (acctMoves_refl (fun _ => rfl))
  have hplan : batchPlan st gs src =
      { origin := .batch, guard := if (ptsRun st gs).advanced then .state st else .unguarded, sources := src,
        merges := (ptsRun st gs).merged, messages := #[], updates := (ptsRun st gs).collected,
        updatesDate := none,
        state := if (ptsRun st gs).advanced then some { st with pts := (ptsRun st gs).value } else none } := by
    unfold batchPlan; rw [sequence_genuine hg]
  rw [hplan]
  refine acctMoves_congr (fun p => ?_) hrun
  unfold RStore.commitAccount
  simp only [← Array.foldl_toList]
  split <;> rfl

/-- An account plan's commit, its guard holding (as `acctG_commit`). -/
theorem acctMoves_commit {shape : Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    {store : Store} {limits : Limits} {p : WritePlan Unit} (hp : PlanOk s limits p)
    (hh : p.guard.holds store.state = true) {r : RStore} {F : Nat} (g : AcctG s r F store.pts) :
    AcctMoves s r (r.commitAccount p) store.pts (store.apply p).pts (p.updates.toList.flatMap delIds) := by
  rcases hp with ⟨st, gs, src, rfl, hg⟩ | ⟨basis, limit, a, hpl, ha⟩
  · have hshape := ptsRun_shape (st := st) hg
    have hplanEq : batchPlan st gs src =
        { origin := .batch, guard := if (ptsRun st gs).advanced then .state st else .unguarded, sources := src,
          merges := (ptsRun st gs).merged, messages := #[], updates := (ptsRun st gs).collected, updatesDate := none,
          state := if (ptsRun st gs).advanced then some { st with pts := (ptsRun st gs).value } else none } := by
      unfold batchPlan; rw [sequence_genuine hg]
    cases hadv : (ptsRun st gs).advanced
    · have hcol := hshape.2 hadv
      rw [apply_same (by rw [hplanEq]) (by rw [hplanEq, hcol]) (by rw [hplanEq, hadv]; rfl)]
      rw [hplanEq, hcol]
      refine acctMoves_refl (fun q => ?_)
      rw [hadv]; rfl
    · have hst : store.state = some st := by
        rw [hplanEq, hadv] at hh; simpa [StateGuard.holds] using hh
      have hpts : (store.apply (batchPlan st gs src)).pts = (ptsRun st gs).value := by
        unfold Store.pts; rw [apply_state, hplanEq, hadv]; rfl
      rw [hpts, pts_of_state hst]
      exact acctMoves_batch h fit hg (by rw [← pts_of_state hst]; exact g)
  · have hq : ∃ q, differencePlan basis a = some q ∧ p.messages = q.messages ∧ p.updates = q.updates ∧
        (∀ st', q.state = some st' → (store.apply p).pts = st'.pts) ∧ q.guard = p.guard := by
      rcases hpl with hpl | hpl
      · exact ⟨p, hpl, rfl, rfl, fun st' hs => by unfold Store.pts; rw [apply_state, hs]; rfl, rfl⟩
      · obtain ⟨q, hq, rfl⟩ := extensionDifferencePlan_eq hpl
        refine ⟨q, hq, rfl, rfl, fun st' hs => ?_, rfl⟩
        rw [(apply_redate store q basis.date basis.seq).2.1]
        unfold Store.pts; rw [apply_state, hs]; rfl
    obtain ⟨q, hq, hqm, hqu, hqp, hqg⟩ := hq
    have hst : store.state = some basis := by
      rw [← hqg, differencePlan_guard hq] at hh; simpa [StateGuard.holds] using hh
    have hcong : ∀ c, ((r.commitAccount p).chat c).history = ((r.commitAccount q).chat c).history := by
      intro c
      unfold RStore.commitAccount
      rw [hqm, hqu]
      cases p.state <;> cases q.state <;> rfl
    rw [pts_of_state hst] at g ⊢
    rw [hqu]
    rcases ha with (⟨e, rfl⟩ | ⟨_, rfl⟩) | ⟨shape0, s₀, hr0, hext, hans⟩
    · simp [differencePlan] at hq
    · simp [differencePlan] at hq
    · have hans := difference_limit_free hans hq
      by_cases hle : basis.pts ≤ s₀.pts
      · obtain ⟨st', hs, W⟩ := acct_difference_writes hr0 h hext fit r hle hans hq
        rw [hqp st' hs]
        refine acctMoves_congr hcong fun c => ?_
        exact ⟨fun _ => Moves.writes (fun i hi => (g c).1.known i hi) (chatLog_account h fit c) (W c) (fun _ h => h.elim) fun _ h => h,
          (W c).outs⟩
      · have ha : a = .differenceEmpty s₀.date s₀.seq () := by
          unfold Server.difference at hans
          rw [ite_true_of (by omega)] at hans
          simp [WireAnswer.toAnswer] at hans; exact hans.symm
        subst ha
        simp only [differencePlan, Option.some.injEq] at hq
        subst hq
        rw [hqp _ rfl]
        exact acctMoves_refl (fun c => (hcong c).trans rfl)

end Proofs
