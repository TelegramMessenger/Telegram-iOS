import Proofs.World.LivenessCover

/-! The liveness invariant through the app's core's steps (a push, a delivered input, a launch, the foreground, the
legacy inputs): `start_ok` for a queue the row left idle, then each row; `linv_step` over every move, and the
terminal world synced. -/

namespace Proofs

open Model SyncCore SyncCore.Account

/-! ### A batch holding an entry's push reaches it, or polls -/

theorem classify_cases (v : Nat) (ah : Bool) (sp : Span) :
    (sp.last ≤ v ∧ classify v ah sp = .alreadyApplied) ∨ (¬ sp.last ≤ v ∧ classify v ah sp = .apply) ∨
    (¬ sp.last ≤ v ∧ classify v ah sp = .gap) := by
  unfold classify
  by_cases h1 : sp.last ≤ v
  · exact .inl ⟨h1, ite_eq_left h1⟩
  · rw [ite_eq_right h1]
    by_cases h2 : (!ah && decide (v + sp.count = sp.last)) = true
    · rw [ite_eq_left h2]; exact .inr (.inl ⟨h1, rfl⟩)
    · rw [ite_eq_right h2]; exact .inr (.inr ⟨h1, rfl⟩)

theorem ptsStep_facts (r : Run Unit) (x : Spanned Unit) :
    r.value ≤ (r.ptsStep x).value ∧ (r.afterHole = true → (r.ptsStep x).afterHole = true) ∧
    (r.advanced = true → (r.ptsStep x).advanced = true) ∧
    (x.span.last ≤ (r.ptsStep x).value ∨ (r.ptsStep x).afterHole = true) ∧
    ((r.ptsStep x).advanced = false → r.advanced = false ∧ (r.ptsStep x).value = r.value) := by
  unfold Run.ptsStep
  rcases classify_cases r.value r.afterHole x.span with ⟨h1, hc⟩ | ⟨h1, hc⟩ | ⟨h1, hc⟩ <;> rw [hc] <;>
    simp only [Run.applySpan] <;> refine ⟨?_, ?_, ?_, ?_, ?_⟩ <;> intros <;> simp_all <;> omega

theorem ptsFold_facts (L : List (Spanned Unit)) (r : Run Unit) :
    r.value ≤ (L.foldl Run.ptsStep r).value ∧ (r.afterHole = true → (L.foldl Run.ptsStep r).afterHole = true) ∧
    (r.advanced = true → (L.foldl Run.ptsStep r).advanced = true) ∧
    ((L.foldl Run.ptsStep r).advanced = false → (L.foldl Run.ptsStep r).value = r.value) := by
  induction L generalizing r with
  | nil => simp
  | cons x L ih =>
    simp only [List.foldl_cons]
    obtain ⟨a1, a2, a3, _, a5⟩ := ptsStep_facts r x
    obtain ⟨b1, b2, b3, b4⟩ := ih (r.ptsStep x)
    refine ⟨by omega, fun h => b2 (a2 h), fun h => b3 (a3 h), fun h => ?_⟩
    have hx : (r.ptsStep x).advanced = false := by
      cases hc : (r.ptsStep x).advanced
      · rfl
      · rw [b3 hc] at h; cases h
    rw [b4 h, (a5 hx).2]

theorem ptsFold_reaches (L : List (Spanned Unit)) (r : Run Unit) :
    ∀ x ∈ L, x.span.last ≤ (L.foldl Run.ptsStep r).value ∨ (L.foldl Run.ptsStep r).afterHole = true := by
  induction L generalizing r with
  | nil => intro x hx; cases hx
  | cons y L ih =>
    intro x hx
    simp only [List.foldl_cons]
    rcases List.mem_cons.mp hx with rfl | hx
    · have hm := ptsFold_facts L (r.ptsStep x)
      rcases (ptsStep_facts r x).2.2.2.1 with h | h
      · exact .inl (by omega)
      · exact .inr (hm.2.1 h)
    · exact ih (r.ptsStep y) x hx


theorem update_span (e : LogEntry) : e.update.span = some ⟨e.pts, e.ptsCount⟩ := rfl

theorem mem_ptsSpans_of_group {gs : Array (UpdateGroup Unit)} {e : LogEntry} (h : e.group ∈ gs) :
    ({ span := ⟨e.pts, e.ptsCount⟩, update := some e.update, peers := () } : Spanned Unit) ∈ ptsSpans gs := by
  unfold ptsSpans
  rw [List.mem_mergeSort]
  refine List.mem_flatMap.mpr ⟨e.group, Array.mem_toList_iff.mpr h, ?_⟩
  simp [LogEntry.group, groupPtsSpans, spannedOf, update_span]

/-- A batch holding an entry's push, or a reset, sequenced from a projection below the entry, either reaches the
entry's pts or is followed by a gap wait or a poll. -/
theorem batch_covers {gs : Array (UpdateGroup Unit)} {e : LogEntry} (h : e.group ∈ gs ∨ UpdateGroup.reset ∈ gs)
    (b : AccountState) (src : Array Unit) (hlt : b.pts < e.pts) :
    (AfterCommit.batch (sequence b gs).followUp (batchPlan b gs src).state).batchCovers (some b) e := by
  simp only [AfterCommit.batchCovers]
  rcases h with h | h
  · have hr := ptsFold_reaches (ptsSpans gs) (Run.start b.pts b.date) _ (mem_ptsSpans_of_group h)
    simp only at hr
    cases hph : ((ptsSpans gs).foldl Run.ptsStep (Run.start b.pts b.date)).afterHole with
    | true =>
      refine .inl ?_
      have : (sequence b gs).missingUpdates = true := by simp [sequence, hph]
      unfold Sequenced.followUp; split <;> simp_all
    | false =>
      rw [hph] at hr
      simp only [Bool.false_eq_true, or_false] at hr
      refine .inr ?_
      by_cases hadv : ((ptsSpans gs).foldl Run.ptsStep (Run.start b.pts b.date)).advanced = true
      · have hseq : (sequence b gs).advanced = true := by simp [sequence, hadv]
        refine ⟨(sequence b gs).state, by simp [batchPlan, hseq], ?_⟩
        simp only [sequence]; exact hr
      · exfalso
        have hv : ((ptsSpans gs).foldl Run.ptsStep (Run.start b.pts b.date)).advanced = false := by
          cases hc : ((ptsSpans gs).foldl Run.ptsStep (Run.start b.pts b.date)).advanced
          · rfl
          · exact absurd hc hadv
        have := (ptsFold_facts _ _).2.2.2 hv
        have h2 : (Run.start b.pts b.date : Run Unit).value = b.pts := rfl
        omega
  · refine .inl ?_
    have : (sequence b gs).hadReset = true := by
      simp only [sequence]; exact Array.any_eq_true'.mpr ⟨_, h, rfl⟩
    unfold Sequenced.followUp; simp [this]

/-! ### A step that leaves a running head -/

theorem items_nil_parts {w : World} (h : w.items = []) :
    w.effects.filterMap Effect.item? = [] ∧ w.requests = [] ∧ w.inbox.filterMap Input.item? = [] ∧ w.timers = [] ∧
      w.accountResets = [] ∧ w.accountResetAnswers = [] ∧ w.firstLaunches = [] ∧ w.firstLaunchAnswers = [] := by
  unfold World.items at h
  simp only [List.append_eq_nil_iff, List.map_eq_nil_iff] at h
  obtain ⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩ := h
  exact ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩

/-- After a core step from a world with no item on its way, the items are the step's effects'. -/
theorem items_after {w W : World} {E : List (Effect Unit)} (hnoItems : w.items = [])
    (heff : W.effects = w.effects ++ E) (hr : W.requests = w.requests) (hi : W.inbox = w.inbox) (ht : W.timers = w.timers)
    (hrs : W.accountResets = w.accountResets) (has : W.accountResetAnswers = w.accountResetAnswers)
    (hfl : W.firstLaunches = w.firstLaunches) (hfa : W.firstLaunchAnswers = w.firstLaunchAnswers) :
    W.items = E.filterMap Effect.item? := by
  obtain ⟨h1, h2, h3, h4, h5, h6, h7, h8⟩ := items_nil_parts hnoItems
  unfold World.items
  rw [heff, hr, hi, ht, hrs, has, hfl, hfa, List.filterMap_append, h1, h2, h3, h4, h5, h6, h7, h8]
  simp

theorem not_mem_of_items_nil_effect {w : World} (hnoItems : w.items = []) {e : Effect Unit} {x : Token × Cls}
    (hx : e.item? = some x) : e ∉ w.effects := by
  intro he
  have := (items_nil_parts hnoItems).1
  rw [List.filterMap_eq_nil_iff] at this
  rw [this e he] at hx; cases hx

theorem not_committed_of_items_nil {w : World} (hnoItems : w.items = []) (t : Token) (r : CommitResult Unit) :
    Input.committed t r ∉ w.inbox := by
  intro he
  have := (items_nil_parts hnoItems).2.2.1
  rw [List.filterMap_eq_nil_iff] at this
  have h := this _ he
  simp [Input.item?] at h

/-- A step that leaves a running head `⟨op, some r⟩` over an idle tail, from a world with no item on its way: the
step's effects carry exactly the new head's item, its commits match the new head's plan. -/
theorem newHead_ok {w W : World} {s' : State Unit} {op : Op Unit} {r : Running Unit} {tail : List (Entry Unit)}
    {E : List (Effect Unit)}
    (hq' : s'.queue = ⟨op, some r⟩ :: tail) (htail : Idle tail) (hvalid : (⟨op, some r⟩ : Entry Unit).valid)
    (hbar : (s'.queue.filter Entry.isBarrier).length ≤ 1) (hnoItems : w.items = [])
    (heff : W.effects = w.effects ++ E) (hr : W.requests = w.requests)
    (hi : W.inbox = w.inbox) (ht : W.timers = w.timers) (hrs : W.accountResets = w.accountResets)
    (has : W.accountResetAnswers = w.accountResetAnswers) (hfl : W.firstLaunches = w.firstLaunches)
    (hfa : W.firstLaunchAnswers = w.firstLaunchAnswers) (hst : W.store = w.store)
    (hitemsE : E.filterMap Effect.item? = [(r.token, r.cls)])
    (hplan : ∀ t p, Effect.commit t p ∈ E → ∃ after, r = .commit t after ∧ PlanMatches p after)
    (hpre : ∀ t f, Effect.replayPrebuilt t f ∈ E → r = .commit t .prebuilt)
    (hproj : ∀ p, s'.stored = some p → NoResetRunning s' → p.pts ≤ w.store.pts)
    (hbasis : ∀ t b l f, (r = .request t (.getDifference b l) f ∨ r = .retry t (.getDifference b l) f) →
      b.pts ≤ w.store.pts)
    (hpoll : s'.stored = none → ∃ ev, op = .fetchDifference ev ∧ NoBasis (some r))
    (hnone : w.store.state = none → s'.stored = none) : LCore W s' := by
  have hitems : W.items = [(r.token, r.cls)] := by rw [items_after hnoItems heff hr hi ht hrs has hfl hfa, hitemsE]
  have hrun : s'.running? = some r := by unfold State.running?; rw [hq']; rfl
  refine ⟨?_, fun _ => by rw [hrun]; rfl, ?_, ?_, hbar, ?_, ?_, ?_, ?_, ?_, ?_, fun _ => by rw [hq']; simp,
    fun h => hnone (hst ▸ h)⟩
  · intro x hx
    rw [hq'] at hx
    rcases List.mem_cons.mp hx with rfl | hx
    · exact hvalid
    · obtain ⟨xop, xr⟩ := x
      have : xr = none := htail _ hx
      subst this
      cases xop <;> trivial
  · intro x hx
    rw [hitems] at hx
    simp only [List.mem_singleton] at hx
    exact ⟨r, hrun, hx⟩
  · intro ρ hρ
    rw [hrun] at hρ; cases hρ
    rw [hitems]; exact List.mem_singleton_self _
  · intro p hp hn; rw [hst]; exact hproj p hp hn
  · intro t b l f h
    rw [hst]
    rcases h with h | h <;> rw [hrun] at h <;> cases h
    · exact hbasis t b l f (.inl rfl)
    · exact hbasis t b l f (.inr rfl)
  · intro t p hm
    rw [heff] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact absurd hm (not_mem_of_items_nil_effect hnoItems (x := (t, Cls.commit)) rfl)
    · obtain ⟨after, hra, hpm⟩ := hplan t p hm
      exact ⟨after, by rw [hrun, hra], hpm⟩
  · intro t f hm
    rw [heff] at hm
    rcases List.mem_append.mp hm with hm | hm
    · exact absurd hm (not_mem_of_items_nil_effect hnoItems (x := (t, Cls.commit)) rfl)
    · rw [hrun, hpre t f hm]
  · intro hn x rest hq
    rw [hq'] at hq
    simp only [List.cons.injEq] at hq
    obtain ⟨rfl, _⟩ := hq
    exact hpoll hn
  · intro t ev fp hm
    rw [hi] at hm
    exact absurd hm (not_committed_of_items_nil hnoItems t _)

/-! ### Starting the head, as equations -/

def announce (c : State Unit) : Array (Effect Unit) := if c.status == .idle then #[.status .catchingUp] else #[]

theorem start_nil {c : State Unit} (hq : c.queue = []) : c.start = Stepped.none c := by
  unfold State.start State.startPlain; rw [hq]

theorem startPlain_fetch {c : State Unit} {ev : Array Unit} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.fetchDifference ev, none⟩ :: rest) :
    c.startPlain = { state := { c with status := .catchingUp, nextToken := c.nextToken + 1,
                                       queue := ⟨.fetchDifference ev, some (.readInputs ⟨c.nextToken⟩)⟩ :: rest },
                     effects := announce c ++ #[.readPollInputs ⟨c.nextToken⟩] } := by
  unfold State.startPlain; rw [hq]
  simp only [State.runPoll, State.effectForHead, State.runHead, State.bump, State.token, hq, announce]

theorem startPlain_batchUpdates {c : State Unit} {gs : Array (UpdateGroup Unit)} {src : Array Unit}
    {rest : List (Entry Unit)} (hq : c.queue = ⟨.batchUpdates gs src, none⟩ :: rest) :
    c.startPlain = { state := { c with nextToken := c.nextToken + 1,
                                       queue := ⟨.batchUpdates gs src, some (.timer ⟨c.nextToken⟩)⟩ :: rest },
                     effects := #[.startTimer ⟨c.nextToken⟩ 0] } := by
  unfold State.startPlain; rw [hq]
  simp only [State.timerForHead, State.effectForHead, State.runHead, State.bump, State.token, hq]

theorem startPlain_gapWait {c : State Unit} {rest : List (Entry Unit)} (hq : c.queue = ⟨.gapWait, none⟩ :: rest) :
    c.startPlain = { state := { c with nextToken := c.nextToken + 1,
                                       queue := ⟨.gapWait, some (.timer ⟨c.nextToken⟩)⟩ :: rest },
                     effects := #[.startTimer ⟨c.nextToken⟩ c.policy.gapWaitMillis] } := by
  unfold State.startPlain; rw [hq]
  simp only [State.timerForHead, State.effectForHead, State.runHead, State.bump, State.token, hq]

theorem startPlain_processBatch {c : State Unit} {gs : Array (UpdateGroup Unit)} {src : Array Unit}
    {rest : List (Entry Unit)} (hq : c.queue = ⟨.processBatch gs src, none⟩ :: rest) {b : AccountState}
    (hb : c.stored = some b) :
    c.startPlain = { state := { c with nextToken := c.nextToken + 1,
                                       queue := ⟨.processBatch gs src, some (.commit ⟨c.nextToken⟩
                                         (.batch (sequence b gs).followUp (batchPlan b gs src).state))⟩ :: rest },
                     effects := #[.commit ⟨c.nextToken⟩ (batchPlan b gs src)] } := by
  unfold State.startPlain; rw [hq]
  simp only [State.runBatch, State.commitForHead, State.effectForHead, State.runHead, State.bump, State.token, hq, hb]

theorem startPlain_dispatch {c : State Unit} {ev : Array Unit} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.dispatchEvents ev, none⟩ :: rest) :
    c.startPlain = { state := { c with nextToken := c.nextToken + 1,
                                       queue := ⟨.dispatchEvents ev, some (.dispatch ⟨c.nextToken⟩)⟩ :: rest },
                     effects := #[.dispatch ⟨c.nextToken⟩ ev] } := by
  unfold State.startPlain; rw [hq]
  simp only [State.effectForHead, State.runHead, State.bump, State.token, hq]

theorem startPlain_custom {c : State Unit} {id : Nat} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.custom id, none⟩ :: rest) :
    c.startPlain = { state := { c with nextToken := c.nextToken + 1,
                                       queue := ⟨.custom id, some (.custom ⟨c.nextToken⟩)⟩ :: rest },
                     effects := #[.runCustom ⟨c.nextToken⟩ id] } := by
  unfold State.startPlain; rw [hq]
  simp only [State.effectForHead, State.runHead, State.bump, State.token, hq]

theorem startPlain_prebuilt {c : State Unit} {f : Unit} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨.replayPrebuilt f, none⟩ :: rest) :
    c.startPlain = { state := { c with nextToken := c.nextToken + 1,
                                       queue := ⟨.replayPrebuilt f, some (.commit ⟨c.nextToken⟩ .prebuilt)⟩ :: rest },
                     effects := #[.replayPrebuilt ⟨c.nextToken⟩ f] } := by
  unfold State.startPlain; rw [hq]
  simp only [State.effectForHead, State.runHead, State.bump, State.token, hq]

theorem start_plain {c : State Unit} {x : Entry Unit} {rest : List (Entry Unit)} (hq : c.queue = x :: rest)
    (hx : x.isBarrier = false ∨ x.running.isSome) : c.start = c.startPlain := by
  unfold State.start
  rw [hq]
  obtain ⟨op, r⟩ := x
  cases op <;> cases r <;> simp_all [Entry.isBarrier]

theorem start_barrier_alone {c : State Unit} {subs : List Nat} {inc : Array Unit}
    (hq : c.queue = [⟨.stateBarrier subs inc, none⟩]) :
    c.start = { state := { c with nextToken := c.nextToken + 1,
                                  queue := [⟨.stateBarrier subs inc, some (.probe ⟨c.nextToken⟩)⟩] },
                effects := #[.probe ⟨c.nextToken⟩] } := by
  unfold State.start; rw [hq]
  simp only [List.isEmpty_nil, ite_true, State.effectForHead, State.runHead, State.bump, State.token, hq]

theorem start_barrier_rest {c : State Unit} {subs : List Nat} {inc : Array Unit} {y : Entry Unit}
    {rest : List (Entry Unit)} (hq : c.queue = ⟨.stateBarrier subs inc, none⟩ :: y :: rest) :
    c.start = ({ c with queue := y :: rest ++ [⟨.stateBarrier subs inc, none⟩] } : State Unit).startPlain := by
  unfold State.start; rw [hq]
  simp only [List.isEmpty_cons, Bool.false_eq_true, ite_false, State.pop, State.append, State.rest, hq,
    List.drop_one, List.tail_cons]

/-! ### Starting the head keeps the invariant -/

/-- An idle entry covers by its op alone: the core's projection does not count. -/
theorem entryCovers_idle {i : List (Input Unit)} {c c' : State Unit} {x : Entry Unit} {e : LogEntry}
    (hx : x.running = none) (h : EntryCovers i c x e) : EntryCovers i c' x e := by
  obtain ⟨op, r⟩ := x
  simp only at hx; subst hx
  cases op <;> simp only [EntryCovers] at h ⊢ <;> exact h

/-- Effects with no item, no commit and no prebuilt replay (a status, a chain's events delivered nowhere). -/
def Inert (E : List (Effect Unit)) : Prop :=
  E.filterMap Effect.item? = [] ∧ (∀ t p, Effect.commit t p ∉ E) ∧ ∀ t f, Effect.replayPrebuilt t f ∉ E

theorem announce_inert (c : State Unit) : Inert (announce c).toList := by
  unfold announce Inert; split <;> simp [Effect.item?]

theorem inert_append {a b : List (Effect Unit)} (ha : Inert a) (hb : Inert b) : Inert (a ++ b) :=
  ⟨by rw [List.filterMap_append, ha.1, hb.1]; rfl, fun t p h => (List.mem_append.mp h).elim (ha.2.1 t p) (hb.2.1 t p),
    fun t f h => (List.mem_append.mp h).elim (ha.2.2 t f) (hb.2.2 t f)⟩

/-- What a row hands `start` (or `startPlain`): an idle queue (but its head), at most one barrier, no item on its way,
a projection at most the store's, and without one, a poll at the head. -/
structure StartPre (w : World) (s : State Unit) : Prop where
  tailIdle : Idle (s.queue.drop 1)
  headIdle : ∀ x rest, s.queue = x :: rest → x.running = none
  barriers : (s.queue.filter Entry.isBarrier).length ≤ 1
  noItems : w.items = []
  projLe : ∀ p, s.stored = some p → p.pts ≤ w.store.pts
  storedPoll : s.stored = none → ∀ x rest, s.queue = x :: rest → ∃ ev, x.op = .fetchDifference ev
  storedQueued : s.stored = none → s.queue ≠ []
  projNone : w.store.state = none → s.stored = none

/-- The world after a core step: the core's new state, the step's effects appended (after an inert prefix). -/
structure After (w W : World) (E : List (Effect Unit)) : Prop where
  effects : W.effects = w.effects ++ E
  requests : W.requests = w.requests
  inbox : W.inbox = w.inbox
  timers : W.timers = w.timers
  resets : W.accountResets = w.accountResets
  answers : W.accountResetAnswers = w.accountResetAnswers
  store : W.store = w.store
  firsts : W.firstLaunches = w.firstLaunches
  firstAnswers : W.firstLaunchAnswers = w.firstLaunchAnswers

/-- The covering a step keeps: every entry above the stored pts that the old queue covered, the new one covers. -/
def CoverMap (w W : World) (s s' : State Unit) : Prop :=
  ∀ e, w.store.pts < e.pts → ∀ x ∈ s.queue, EntryCovers w.inbox s x e → ∃ y ∈ s'.queue, EntryCovers W.inbox s' y e

theorem filter_barrier_head {op : Op Unit} {r r' : Option (Running Unit)} {tail : List (Entry Unit)} :
    ((⟨op, r'⟩ :: tail : List (Entry Unit)).filter Entry.isBarrier).length =
      ((⟨op, r⟩ :: tail : List (Entry Unit)).filter Entry.isBarrier).length := by
  cases op <;> simp [List.filter_cons, Entry.isBarrier]

/-- `startPlain` on a non-barrier idle head. -/
theorem startPlain_ok {w W : World} {s : State Unit} (P : StartPre w s) {E₀ : List (Effect Unit)} (h₀ : Inert E₀)
    (A : After w W (E₀ ++ s.startPlain.effects.toList)) {x : Entry Unit} {tail : List (Entry Unit)}
    (hq : s.queue = x :: tail) (hnb : x.isBarrier = false) :
    LCore W s.startPlain.state ∧ CoverMap w W s s.startPlain.state := by
  have hx := P.headIdle x tail hq
  have htail : Idle tail := by have := P.tailIdle; rw [hq] at this; simpa using this
  obtain ⟨op, r0⟩ := x
  simp only at hx; subst hx
  -- the tail's entries keep their cover
  have tailCover : ∀ (s' : State Unit) (r : Running Unit), s'.queue = ⟨op, some r⟩ :: tail →
      (∀ e, w.store.pts < e.pts → EntryCovers w.inbox s ⟨op, none⟩ e → EntryCovers W.inbox s' ⟨op, some r⟩ e) →
      CoverMap w W s s' := by
    intro s' r hq' hhead e hlt y hy hcov
    rw [hq] at hy
    rcases List.mem_cons.mp hy with rfl | hy
    · exact ⟨_, by rw [hq']; exact List.mem_cons_self .., hhead e hlt hcov⟩
    · exact ⟨y, by rw [hq']; exact List.mem_cons_of_mem _ hy, entryCovers_idle (htail y hy) (A.inbox ▸ hcov)⟩
  have hbar : ∀ r, ((⟨op, some r⟩ :: tail : List (Entry Unit)).filter Entry.isBarrier).length ≤ 1 := by
    intro r; rw [filter_barrier_head (r := none)]; rw [← hq]; exact P.barriers
  cases op with
  | fetchDifference ev =>
    rw [startPlain_fetch hq] at A ⊢
    refine ⟨newHead_ok rfl htail trivial (hbar _) P.noItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers
      A.store ?_ ?_ ?_ (fun p hp _ => P.projLe p hp) ?_ (fun _ => ⟨ev, rfl, trivial⟩) (fun h => P.projNone h), tailCover _ _ rfl (fun _ _ _ => trivial)⟩
    · have := (inert_append h₀ (announce_inert s)).1
      simp only [Array.toList_append, ← List.append_assoc, List.filterMap_append, this]; rfl
    · intro t p hm
      simp only [Array.toList_append, ← List.append_assoc, List.mem_append] at hm
      rcases hm with (hm | hm) | hm
      · exact absurd hm (h₀.2.1 t p)
      · exact absurd hm ((announce_inert s).2.1 t p)
      · simp at hm
    · intro t f hm
      simp only [Array.toList_append, ← List.append_assoc, List.mem_append] at hm
      rcases hm with (hm | hm) | hm
      · exact absurd hm (h₀.2.2 t f)
      · exact absurd hm ((announce_inert s).2.2 t f)
      · simp at hm
    · intro t b l f h; rcases h with h | h <;> cases h
  | batchUpdates gs src =>
    rw [startPlain_batchUpdates hq] at A ⊢
    refine ⟨newHead_ok rfl htail trivial (hbar _) P.noItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers
      A.store ?_ ?_ ?_ (fun p hp _ => P.projLe p hp) ?_ ?_ (fun h => P.projNone h), tailCover _ _ rfl (fun _ _ h => by simpa [EntryCovers] using h)⟩
    · simp only [List.filterMap_append, h₀.1]; rfl
    · intro t p hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.1 t p)
      · simp at hm
    · intro t f hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.2 t f)
      · simp at hm
    · intro t b l f h; rcases h with h | h <;> cases h
    · intro hn; obtain ⟨ev, h⟩ := P.storedPoll hn _ _ hq; cases h
  | gapWait =>
    rw [startPlain_gapWait hq] at A ⊢
    refine ⟨newHead_ok rfl htail trivial (hbar _) P.noItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers
      A.store ?_ ?_ ?_ (fun p hp _ => P.projLe p hp) ?_ ?_ (fun h => P.projNone h), tailCover _ _ rfl (fun _ _ _ => trivial)⟩
    · simp only [List.filterMap_append, h₀.1]; rfl
    · intro t p hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.1 t p)
      · simp at hm
    · intro t f hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.2 t f)
      · simp at hm
    · intro t b l f h; rcases h with h | h <;> cases h
    · intro hn; obtain ⟨ev, h⟩ := P.storedPoll hn _ _ hq; cases h
  | processBatch gs src =>
    obtain ⟨b, hb⟩ : ∃ b, s.stored = some b := by
      cases hs : s.stored with
      | some b => exact ⟨b, rfl⟩
      | none => obtain ⟨ev, h⟩ := P.storedPoll hs _ _ hq; cases h
    rw [startPlain_processBatch hq hb] at A ⊢
    refine ⟨newHead_ok rfl htail trivial (hbar _) P.noItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers
      A.store ?_ ?_ ?_ (fun p hp _ => P.projLe p hp) ?_ ?_ (fun h => P.projNone h), tailCover _ _ rfl ?_⟩
    · simp only [List.filterMap_append, h₀.1]; rfl
    · intro t p hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.1 t p)
      · simp only [List.mem_singleton, Effect.commit.injEq] at hm
        obtain ⟨rfl, rfl⟩ := hm
        exact ⟨_, rfl, fun _ => rfl, ⟨fun _ _ _ h => (by cases h), fun _ _ _ => rfl⟩⟩
    · intro t f hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.2 t f)
      · simp at hm
    · intro t b l f h; rcases h with h | h <;> cases h
    · intro hn; simp only at hn; rw [hb] at hn; cases hn
    · intro e hlt hcov
      simp only [EntryCovers] at hcov ⊢
      have hbe := P.projLe b hb
      simp only [hb]
      exact batch_covers hcov b src (by omega)
  | dispatchEvents ev =>
    rw [startPlain_dispatch hq] at A ⊢
    refine ⟨newHead_ok rfl htail trivial (hbar _) P.noItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers
      A.store ?_ ?_ ?_ (fun p hp _ => P.projLe p hp) ?_ ?_ (fun h => P.projNone h), tailCover _ _ rfl (fun _ _ h => by simp [EntryCovers] at h)⟩
    · simp only [List.filterMap_append, h₀.1]; rfl
    · intro t p hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.1 t p)
      · simp at hm
    · intro t f hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.2 t f)
      · simp at hm
    · intro t b l f h; rcases h with h | h <;> cases h
    · intro hn; obtain ⟨ev, h⟩ := P.storedPoll hn _ _ hq; cases h
  | custom id =>
    rw [startPlain_custom hq] at A ⊢
    refine ⟨newHead_ok rfl htail trivial (hbar _) P.noItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers
      A.store ?_ ?_ ?_ (fun p hp _ => P.projLe p hp) ?_ ?_ (fun h => P.projNone h), tailCover _ _ rfl (fun _ _ h => by simp [EntryCovers] at h)⟩
    · simp only [List.filterMap_append, h₀.1]; rfl
    · intro t p hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.1 t p)
      · simp at hm
    · intro t f hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.2 t f)
      · simp at hm
    · intro t b l f h; rcases h with h | h <;> cases h
    · intro hn; obtain ⟨ev, h⟩ := P.storedPoll hn _ _ hq; cases h
  | replayPrebuilt f =>
    rw [startPlain_prebuilt hq] at A ⊢
    refine ⟨newHead_ok rfl htail trivial (hbar _) P.noItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers
      A.store ?_ ?_ ?_ (fun p hp _ => P.projLe p hp) ?_ ?_ (fun h => P.projNone h), tailCover _ _ rfl (fun _ _ h => by simp [EntryCovers] at h)⟩
    · simp only [List.filterMap_append, h₀.1]; rfl
    · intro t p hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.1 t p)
      · simp at hm
    · intro t f' hm; rcases List.mem_append.mp hm with hm | hm
      · exact absurd hm (h₀.2.2 t f')
      · simp only [List.mem_singleton, Effect.replayPrebuilt.injEq] at hm; obtain ⟨rfl, _⟩ := hm; rfl
    · intro t b l f h; rcases h with h | h <;> cases h
    · intro hn; obtain ⟨ev, h⟩ := P.storedPoll hn _ _ hq; cases h
  | stateBarrier subs inc => simp [Entry.isBarrier] at hnb

/-! ### A terminal world is synced -/

/-- The server answers every account request. -/
theorem answerOf_some (w : World) (r : Request) : (w.answerOf r).isSome := by
  unfold World.answerOf
  cases r with
  | firstPage _ _ => simp [Request.wire, Server.answer, WireAnswer.toAnswer]
  | getDifference s l =>
    simp only [Request.wire, Server.answer, Option.bind_some, Option.isSome_map]
    unfold Server.difference
    split
    · simp [WireAnswer.toAnswer]
    · split
      · simp [WireAnswer.toAnswer]
      · dsimp only; split <;> simp [WireAnswer.toAnswer]

/-- Below the server's pts there is an entry above any value the chain started at or above. -/
theorem LogChain.top {p q : Nat} {log : List LogEntry} (h : LogChain p log q) (hlt : p < q) : ∃ e ∈ log, e.pts = q := by
  induction h with
  | nil => omega
  | @cons p' q' e rest _ he hrest ih =>
    by_cases h' : e.pts < q'
    · obtain ⟨x, hx, hxq⟩ := ih h'; exact ⟨x, List.mem_cons_of_mem _ hx, hxq⟩
    · exact ⟨e, List.mem_cons_self .., by have := hrest.bounds.1; omega⟩

theorem LogChain.above {p q : Nat} {log : List LogEntry} (h : LogChain p log q) {x : Nat} (hpx : p ≤ x) (hxq : x < q) :
    ∃ e ∈ log, x < e.pts := by
  obtain ⟨e, he, heq⟩ := h.top (by omega)
  exact ⟨e, he, by omega⟩

theorem quiescent_of {w w' : World} (c : Choice) (hq : c.quiescent = true)
    (hw : w.chan.watches = [] ∨ c.isUnwatch = true) (h : w.next c = some w') : QuiescentStep w w' :=
  ⟨c, hq, hw, h⟩

end Proofs
