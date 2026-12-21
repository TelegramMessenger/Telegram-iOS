import Proofs.One.SpChat

/-!
P outside the main history of every account chat (phase C4k), kept by the account's commits: `AcctSp`, each chat's
`SpOk` over its server ids with no fill mark (only a channel thread's fill raises one). Each commit is the chain
`acctG_commit` walks, every step a `Writes`, so `SpOk.writes` keeps it with `AcctG` before and after.
-/

namespace Proofs

open Model SyncCore SyncCore.History SyncCore.Account

/-- The spaces map of the finer store is shaped as the standalone world's. -/
theorem _root_.Model.RStore.spacesShape (r : RStore) : SpacesShape r.spacesOf := by
  intro i sp h
  simp only [RStore.spacesOf, MsgSpaces.spaces, List.mem_cons, List.mem_append, List.mem_map,
    List.mem_flatMap, Option.mem_toList, List.mem_filter] at h
  rcases h with h | ⟨th, _, h | ⟨t, ⟨_, hc⟩, h⟩⟩ | ⟨t, ⟨_, hc⟩, h⟩
  · exact Or.inl h
  · exact Or.inr (Or.inr (Or.inl ⟨th, h⟩))
  · refine Or.inr (Or.inr (Or.inr ⟨th, ?_⟩))
    subst h
    simp only [HStore.threadTagSpaces, List.mem_map]
    exact ⟨t, by simpa using hc, rfl⟩
  · refine Or.inr (Or.inl ?_)
    subst h
    simp only [tagSpaces, List.mem_map]
    exact ⟨t, by simpa using hc, rfl⟩

/-- An account chat's server ids. -/
def acctIds (s : Server) (p : PeerId) : List Nat :=
  (s.chats.filter fun st => st.peer.toPeerId == p).flatMap fun st => st.messages.map (·.id)

theorem acctCur_iff (s : Server) (p : PeerId) (i : Nat) : AcctCur s p i ↔ i ∈ acctIds s p := by
  simp only [AcctCur, acctIds, List.mem_flatMap, List.mem_filter, List.mem_map, beq_iff_eq]
  constructor
  · rintro ⟨st, hst, hp, m, hm, rfl⟩; exact ⟨st, ⟨hst, hp⟩, m, hm, rfl⟩
  · rintro ⟨st, ⟨hst, hp⟩, m, hm, rfl⟩; exact ⟨st, hst, hp, m, hm, rfl⟩

theorem Writes.marks {m : Nat → List Space} {log : List LogEntry} {cur mine : Nat → Prop} {P Q : Nat} {h t : HStore}
    {D : List Nat} (W : Writes m log cur mine P Q h t D) : t.marks = h.marks := by
  obtain ⟨xs, d, _, hd, Dr⟩ := W
  rw [Dr.marks]
  rcases hd with rfl | ⟨_, rfl⟩
  · simp
  · rfl

/-- Every account chat's P outside the main history, with no fill mark. -/
def AcctSp (s : Server) (r : RStore) : Prop :=
  ∀ p, SpOk r.spacesOf (acctIds s p) (r.chat p).history ∧ (r.chat p).history.marks = []

theorem acctSp_congr {s : Server} {r r' : RStore} (hc : ∀ p, (r'.chat p).history = (r.chat p).history)
    (hs : r'.spaces = r.spaces) (g : AcctSp s r) : AcctSp s r' := fun p => by
  rw [hc p, RStore.spacesOf_congr hs]; exact g p

/-- A write of every chat as a batch of the log, `AcctG` before and after it. -/
theorem AcctSp.writes {shape : Model.Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    {r r' : RStore} {F F' P Q : Nat} (sp : AcctSp s r) (g : AcctG s r F P) (g' : AcctG s r' F' Q)
    (hs : r'.spaces = r.spaces) {D : List Nat}
    (W : ∀ p, Writes r.spacesOf s.accountLog (AcctCur s p) (AcctMine s p) P Q (r.chat p).history (r'.chat p).history D) :
    AcctSp s r' := fun p => by
  rw [RStore.spacesOf_congr hs]
  exact ⟨(sp p).1.writes r.spacesShape (acctCur_iff s p) (chatLog_account h fit p) (g p).1 (g' p).1 (W p),
    by rw [(W p).marks]; exact (sp p).2⟩

/-- The run so far keeps every chat's invariant and P at its value. -/
theorem acctSp_run {shape : Model.Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog) {r : RStore}
    {F : Nat} : ∀ (l : List (Spanned Unit)), (∀ x ∈ l, GenuineSpanned s x) → ∀ run : Run Unit,
      AcctG s (run.collected.toList.foldl RStore.applyAccountUpdate r) F run.value →
      AcctSp s (run.collected.toList.foldl RStore.applyAccountUpdate r) →
      AcctSp s ((l.foldl Run.ptsStep run).collected.toList.foldl RStore.applyAccountUpdate r)
  | [], _, _, _, sp => sp
  | x :: rest, hl, run, g, sp => by
    simp only [List.foldl_cons]
    obtain ⟨e, he, hspan, hup⟩ := hl x (List.mem_cons_self ..)
    have step : AcctG s ((Run.ptsStep run x).collected.toList.foldl RStore.applyAccountUpdate r) F (Run.ptsStep run x).value ∧
        AcctSp s ((Run.ptsStep run x).collected.toList.foldl RStore.applyAccountUpdate r) := by
      unfold Run.ptsStep
      rw [hspan, hup]
      match hcl : classify run.value run.afterHole ⟨e.pts, e.ptsCount⟩ with
      | .alreadyApplied =>
        simp only [keptWhenApplied, update_not_webPage, Bool.false_eq_true, ↓reduceIte, Array.append_empty]
        exact ⟨g, sp⟩
      | .apply =>
        have happly := classify_apply_spec hcl
        simp only [Run.applySpan, Option.toArray_some, Array.toList_append, List.foldl_append, List.foldl_cons,
          List.foldl_nil]
        generalize run.collected.toList.foldl RStore.applyAccountUpdate r = r0 at g sp
        exact ⟨acctG_entry h fit g he happly, sp.writes h fit g (acctG_entry h fit g he happly)
          (applyAccountUpdate_spaces r0 _) (acct_entry_writes h fit r0 he happly)⟩
      | .gap => exact ⟨g, sp⟩
    exact acctSp_run h fit rest (fun y hy => hl y (List.mem_cons_of_mem _ hy)) _ step.1 step.2

/-- An account plan's commit, its guard holding: every chat's P, with no fill mark. -/
theorem acctSp_commit {shape : Model.Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    {store : Store} {limits : Limits} {p : WritePlan Unit} (hp : PlanOk s limits p)
    (hh : p.guard.holds store.state = true) {r : RStore} {F : Nat} (g : AcctG s r F store.pts) (sp : AcctSp s r) :
    AcctSp s (r.commitAccount p) := by
  have hsp := commitAccount_spaces r p
  rcases hp with ⟨st, gs, src, rfl, hg⟩ | ⟨basis, limit, a, hpl, ha⟩
  · have hshape := ptsRun_shape (st := st) hg
    have hplanEq : batchPlan st gs src =
        { origin := .batch, guard := if (ptsRun st gs).advanced then .state st else .unguarded, sources := src,
          merges := (ptsRun st gs).merged, messages := #[], updates := (ptsRun st gs).collected, updatesDate := none,
          state := if (ptsRun st gs).advanced then some { st with pts := (ptsRun st gs).value } else none } := by
      unfold batchPlan; rw [sequence_genuine hg]
    cases hadv : (ptsRun st gs).advanced
    · have hcol := hshape.2 hadv
      refine acctSp_congr (fun q => ?_) hsp sp
      rw [hplanEq, hcol, hadv]; rfl
    · have hst : store.state = some st := by
        rw [hplanEq, hadv] at hh; simpa [StateGuard.holds] using hh
      have g0 : AcctG s r F st.pts := by rw [← pts_of_state hst]; exact g
      have hrun := acctSp_run h fit (r := r) (ptsSpans gs) (ptsSpans_genuine hg) (Run.start st.pts st.date) g0 sp
      refine acctSp_congr (fun q => ?_) ?_ hrun
      · rw [hplanEq]
        unfold RStore.commitAccount
        simp only [← Array.foldl_toList]
        split <;> rfl
      · rw [hsp]
        exact (foldl_spaces _ (fun b u => applyAccountUpdate_spaces b u) _ r).symm
  · have hq : ∃ q, differencePlan basis a = some q ∧ p.messages = q.messages ∧ p.updates = q.updates ∧
        (∀ st', q.state = some st' → (store.apply p).pts = st'.pts) ∧ q.guard = p.guard := by
      rcases hpl with hpl | hpl
      · exact ⟨p, hpl, rfl, rfl, fun st' hs => by unfold Store.pts; rw [apply_state, hs]; rfl, rfl⟩
      · obtain ⟨q, hq, rfl⟩ := extensionDifferencePlan_eq hpl
        refine ⟨q, hq, rfl, rfl, fun st' hs => ?_, rfl⟩
        rw [(apply_redate store q basis.date basis.seq).2.1]
        unfold Store.pts; rw [apply_state, hs]; rfl
    obtain ⟨q, hq, hqm, hqu, _, hqg⟩ := hq
    have hst : store.state = some basis := by
      rw [← hqg, differencePlan_guard hq] at hh; simpa [StateGuard.holds] using hh
    have hcong : ∀ c, ((r.commitAccount p).chat c).history = ((r.commitAccount q).chat c).history := by
      intro c
      unfold RStore.commitAccount
      rw [hqm, hqu]
      cases p.state <;> cases q.state <;> rfl
    have hsp' : (r.commitAccount p).spaces = (r.commitAccount q).spaces := by
      rw [hsp, commitAccount_spaces]
    rw [pts_of_state hst] at g
    rcases ha with (⟨e, rfl⟩ | ⟨_, rfl⟩) | ⟨shape0, s₀, hr0, hext, hans⟩
    · simp [differencePlan] at hq
    · simp [differencePlan] at hq
    · have hans := difference_limit_free hans hq
      by_cases hle : basis.pts ≤ s₀.pts
      · obtain ⟨st', hs, W⟩ := acct_difference_writes hr0 h hext fit r hle hans hq
        have g' : AcctG s (r.commitAccount q) F st'.pts := fun c => (g c).writes (chatLog_account h fit c) (W c)
        exact acctSp_congr hcong hsp' (sp.writes h fit g g' (commitAccount_spaces r q) W)
      · have ha : a = .differenceEmpty s₀.date s₀.seq () := by
          unfold Server.difference at hans
          rw [ite_true_of (by omega)] at hans
          simp [WireAnswer.toAnswer] at hans; exact hans.symm
        subst ha
        simp only [differencePlan, Option.some.injEq] at hq
        subst hq
        exact acctSp_congr hcong hsp' sp


/-- The account reset's write of one chat is one of the four forms `spOk_accountReset` takes, raised. -/
theorem accountReset_forms (m : Nat → List Space) (c : RChat) (t : ResetTop) (past : Bool) :
    ∃ X : HStore, (c.accountReset m t past).history = X.raised ∧
      (X = accountResetStoreAll m c.history [] ∨ (∃ top, X = accountResetStoreAll m c.history [top]) ∨
        (∃ top, X = accountResetPastStoreAll m c.history top) ∨ X = accountResetPastNoTopAll c.history) := by
  by_cases ht : ∃ top, t.listed = true ∧ t.top = some top
  · obtain ⟨top, h1, h2⟩ := ht
    rw [RChat.accountReset_history_top c h1 h2]
    cases past
    · exact ⟨_, rfl, .inr (.inl ⟨top, rfl⟩)⟩
    · exact ⟨_, rfl, .inr (.inr (.inl ⟨top, rfl⟩))⟩
  · rw [RChat.accountReset_history_other c (fun top h1 h2 => ht ⟨top, h1, h2⟩)]
    cases hb : (t.listed && past)
    · exact ⟨_, rfl, .inl rfl⟩
    · exact ⟨_, rfl, .inr (.inr (.inr rfl))⟩

/-- The account reset's write of every chat its answer names: P, and no fill mark. -/
theorem acctSp_resets {shape : Model.Shape} {s : Server} (h : ServerReachable shape s) (fit : LogFits s.accountLog)
    (past : Bool) (tops : List ResetTop) (hnd : (tops.map (·.peer)).Nodup) {r : RStore} (sp : AcctSp s r) :
    AcctSp s (tops.foldl (fun r t => r.resetChat t past) r) := by
  intro p
  have hsp : (tops.foldl (fun r t => r.resetChat t past) r).spaces = r.spaces :=
    foldl_spaces _ (fun b t => spaces_resetChat b t past) _ r
  rw [RStore.spacesOf_congr hsp]
  rcases resets_history past p tops r hnd with ⟨t, _, _, hh⟩ | ⟨_, hh⟩
  · rw [hh]
    obtain ⟨X, hX, hforms⟩ := accountReset_forms r.spacesOf (r.chat p) t past
    rw [hX]
    have L := chatLog_account h fit p
    exact spOk_accountReset r.spacesShape (sp p).2
      (fun i hi => L.real i (L.curMade i ((acctCur_iff s p i).mpr hi)).2) hforms
  · rw [hh]; exact sp p

end Proofs
