import Proofs.One.Silent

/-!
status_sound (phase B, Task 9): `chatListCurrent` is reported only when the chain committed, the page was read with no
hole above it, and none of the glue's page's channels has work in the channel machine as it is after the step. The
priority machine is told of work only with the glue's page as it is then (`refreshPending`, `asRun`'s `pageReport`), so
every report judges that page; it knows a page only when the glue read one (`KnownOk`).
-/

namespace SyncCore.One

variable {H : Type}

/-! ### The priority machine's reports -/

theorem stepMain_none_or (q : Priority.State) (y : Priority.Input) :
    q.step y = q.stepMain y ∧ q.policy.kind = .mainApp ∨ q.step y = Priority.Stepped.none q := by
  cases h : q.policy.kind
  · exact .inl ⟨Priority.step_main q y h, rfl⟩
  · exact .inr (Priority.ext_inert q y h)

theorem known_step (q : Priority.State) (y : Priority.Input) (hy : ∀ cs hole p, y ≠ .firstPage cs hole p) :
    (q.step y).state.known = q.known := by
  rcases stepMain_none_or q y with ⟨e, _⟩ | e <;> rw [e]
  · cases y with
    | chainStarted =>
      simp only [Priority.State.stepMain, Priority.State.onChainStarted]
      cases q.held <;> by_cases hp : q.phase = .catchingUp <;> simp [hp]
    | chainEnded => exact (Priority.settle_fields _).2.2.2.1
    | idle =>
      simp only [Priority.State.stepMain, Priority.State.onIdle, Priority.State.release]
      by_cases hp : q.phase = .idle <;> cases q.held <;> simp [hp]
    | firstPage cs hole p => exact absurd rfl (hy cs hole p)
    | pending p => exact (Priority.settle_fields _).2.2.2.1
    | timerFired t =>
      simp only [Priority.State.stepMain, Priority.State.onTimerFired, Priority.State.release]
      split
      · split <;> rfl
      · rfl
  · rfl

/-- No report but at a settle of the page's work: a chain's start, the idle and the cap report no current page. -/
theorem no_report (q : Priority.State) (y : Priority.Input)
    (hy : y = .chainStarted ∨ y = .idle ∨ ∃ t, y = .timerFired t) :
    Priority.Effect.status .chatListCurrent ∉ (q.step y).effects := by
  rcases stepMain_none_or q y with ⟨e, _⟩ | e <;> rw [e]
  · rcases hy with rfl | rfl | ⟨t, rfl⟩
    · simp only [Priority.State.stepMain, Priority.State.onChainStarted]
      cases q.held <;> by_cases hp : q.phase = .catchingUp <;> simp [hp]
    · simp only [Priority.State.stepMain, Priority.State.onIdle, Priority.State.release]
      by_cases hp : q.phase = .idle <;> cases q.held <;> simp [hp]
    · simp only [Priority.State.stepMain, Priority.State.onTimerFired, Priority.State.release]
      split
      · split <;> simp
      · simp [Priority.Stepped.none]
  · simp [Priority.Stepped.none]

/-- A report of the page's work, current: the page, its hole and its work are the input's. -/
theorem firstPage_reported (q : Priority.State) (cs : List ChannelId) (hole : Bool) (p : List ChannelId)
    (h : Priority.Effect.status .chatListCurrent ∈ (q.step (.firstPage cs hole p)).effects) :
    (q.step (.firstPage cs hole p)).state.committed = true ∧ hole = false ∧ ∀ c ∈ cs, c ∉ p := by
  have hc := (Priority.chatListCurrent_reported q _ h).1
  rcases stepMain_none_or q (.firstPage cs hole p) with ⟨e, hk⟩ | e
  · have hf := Priority.step_firstPageInput q cs hole p hk
    rw [e] at hc hf ⊢
    simp only [Priority.State.stepMain] at hc hf ⊢
    have hs := Priority.settle_fields { q with known := true, firstPage := cs, holeAbove := hole, pending := p }
    simp only [Priority.State.current, Bool.and_eq_true, Bool.not_eq_true', List.all_eq_true] at hc
    obtain ⟨⟨⟨hcm, _⟩, hho⟩, hall⟩ := hc
    refine ⟨hcm, ?_, ?_⟩
    · rw [hs.2.2.2.2.1] at hho; exact hho
    · intro c hcs
      have := hall c (by rw [hs.1]; exact hcs)
      rw [hs.2.1] at this
      simpa using this
  · rw [e] at h; simp [Priority.Stepped.none] at h

/-! ### Where a report comes from -/

def reportEffect : Effect H := .machine (.priority (.status .chatListCurrent))

def Reported (E : Array (Effect H)) : Prop := reportEffect ∈ E.toList

/-- The page's report sound: the chain committed, the page read with no hole above, none of its channels working. -/
def Sound (s : State H) : Prop :=
  s.sync.priority.committed = true ∧ s.glue.page.known = true ∧ s.glue.page.holeAbove = false ∧
    ∀ c ∈ s.glue.page.channels, Priority.channelHasWork (s.sync.channels.get c) = false

theorem not_reported_glue {E : Array (Effect H)} (h : GlueOnly E) : ¬ Reported E := by
  intro hr; have := h _ hr; simp [reportEffect, Effect.domain?] at this

theorem reported_append {E F : Array (Effect H)} (h : Reported (E ++ F)) : Reported E ∨ Reported F := by
  simp only [Reported, Array.toList_append, List.mem_append] at h; exact h

theorem release_no_priority (s : State H) (capped : Bool) :
    ∀ e ∈ (s.release capped).effects.toList, ∀ pe, e ≠ .machine (.priority pe) := by
  intro e he pe hpe
  subst hpe
  rw [release_effects] at he
  simp only [Array.toList_append, List.mem_append] at he
  rcases he with ((he | he) | he) | he
  · simp [State.handBack] at he
  · simp only [releaseOffers, Array.toList_append, List.mem_append, List.mem_map] at he
    rcases he with ((⟨_, _, h⟩ | ⟨_, _, h⟩) | ⟨_, _, h⟩) | ⟨_, _, h⟩ <;> cases h
  · simp only [State.refreshHeldEffect] at he; split at he <;> simp at he
  · simp at he

theorem priorityGlue_report (s : State H) (e : Priority.Effect) (h : Reported (s.priorityGlue e).effects) :
    e = .status .chatListCurrent := by
  unfold Reported reportEffect at h
  cases e with
  | hold c =>
    simp only [State.priorityGlue, Array.toList_append, List.mem_append] at h
    rcases h with h | h
    · simp at h
    · simp only [State.refreshHeldEffect] at h; split at h <;> simp at h
  | release c cap =>
    simp only [State.priorityGlue, Array.toList_append, List.mem_append] at h
    rcases h with h | h
    · simp at h
    · exact absurd rfl (release_no_priority s cap _ h (.status .chatListCurrent))
  | status st => simp only [State.priorityGlue] at h; simp at h; rw [h]
  | startTimer t ms => simp [State.priorityGlue] at h

theorem foldl_reported {α : Type} (l : List α) (f : State H → α → Stepped H) (acc : Stepped H)
    (h : Reported (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).effects) :
    Reported acc.effects ∨ ∃ a ∈ l, ∃ t, Reported (f t a).effects := by
  induction l generalizing acc with
  | nil => exact .inl h
  | cons a l ih =>
    rcases ih _ h with h' | ⟨b, hb, t, ht⟩
    · rcases reported_append h' with h'' | h''
      · exact .inl h''
      · exact .inr ⟨a, List.mem_cons_self, _, h''⟩
    · exact .inr ⟨b, List.mem_cons_of_mem _ hb, t, ht⟩

theorem stepPriority_report (s : State H) (y : Priority.Input) (h : Reported (s.stepPriority y).effects) :
    Priority.Effect.status .chatListCurrent ∈ (s.sync.priority.step y).effects := by
  unfold State.stepPriority at h; dsimp only at h
  rw [← Array.foldl_toList] at h
  rcases foldl_reported _ (fun t e => t.priorityGlue e) _ h with h' | ⟨e, he, t, ht⟩
  · simp [Reported] at h'
  · rw [priorityGlue_report t e ht] at he; simpa using he

theorem priorityGlue_page (s : State H) (e : Priority.Effect) : (s.priorityGlue e).state.glue.page = s.glue.page := by
  unfold State.priorityGlue; split <;> rfl

theorem stepPriority_page (s : State H) (y : Priority.Input) : (s.stepPriority y).state.glue.page = s.glue.page := by
  unfold State.stepPriority; dsimp only
  exact arrayFoldl_field (fun t : State H => t.glue.page)
    (g := fun acc e => { state := (acc.state.priorityGlue e).state, effects := acc.effects ++ (acc.state.priorityGlue e).effects }) _
    (fun acc e => priorityGlue_page acc.state e) _

theorem not_pendingAmong (ch : Channels.State H) (ids : List ChannelId) (c : ChannelId) (hc : c ∈ ids)
    (hn : c ∉ Priority.pendingAmong ch ids) : Priority.channelHasWork (ch.get c) = false := by
  simp only [Priority.pendingAmong, List.mem_filter, not_and] at hn
  cases hw : Priority.channelHasWork (ch.get c)
  · rfl
  · exact absurd hw (hn hc)

/-- The page's report the glue gives the priority machine, when it reports a current page, is sound after it. -/
theorem pageReport_sound (s : State H) (page : Page) (hk : page.known = true)
    (h : Reported ((s.withPage page).stepPriority
      (.firstPage page.channels page.holeAbove (Priority.pendingAmong s.sync.channels page.channels))).effects) :
    Sound ((s.withPage page).stepPriority
      (.firstPage page.channels page.holeAbove (Priority.pendingAmong s.sync.channels page.channels))).state := by
  have hr := stepPriority_report _ _ h
  have hf := firstPage_reported _ _ _ _ hr
  have hsync := stepPriority_sync (s.withPage page) (.firstPage page.channels page.holeAbove (Priority.pendingAmong s.sync.channels page.channels))
  have hpage := stepPriority_page (s.withPage page) (.firstPage page.channels page.holeAbove (Priority.pendingAmong s.sync.channels page.channels))
  refine ⟨?_, ?_, ?_, ?_⟩
  · rw [hsync]; exact hf.1
  · rw [hpage]; exact hk
  · rw [hpage]; exact hf.2.1
  · intro c hc
    rw [hpage] at hc
    rw [hsync]
    exact not_pendingAmong _ _ c hc (hf.2.2 c hc)

theorem refreshPending_sound (s : State H) (force : Bool) (h : Reported (s.refreshPending force).effects) :
    Sound (s.refreshPending force).state := by
  unfold State.refreshPending at h ⊢
  split at h
  · simp [Reported, State.unchanged] at h
  · rename_i hc
    dsimp only at h ⊢
    rw [if_neg hc]
    split at h
    · rename_i hp
      rw [if_pos hp]
      have hk : s.glue.page.known = true := by
        simp only [Bool.or_eq_true, Bool.not_eq_true'] at hc
        cases hkn : s.glue.page.known
        · simp [hkn] at hc
        · rfl
      exact pageReport_sound s _ hk h
    · simp [Reported, State.unchanged] at h

/-! ### The config and whether the page is read, which only the host's read changes -/

def State.ck (s : State H) : Config × Bool × Clock × Nat := (s.config, s.glue.page.known, s.clock, s.glue.holdStart)

theorem gate_ck (s : State H) (x : Sync.Input H) (tag : Option H) : (s.gate x tag).state.ck = s.ck := by
  unfold State.gate; split
  · rfl
  · split <;> rfl

theorem holdPost_ck (s : State H) (x : Sync.Input H) : (s.holdPost x).state.ck = s.ck := by
  unfold State.holdPost
  split <;> (try split) <;> (try split) <;> rfl

theorem post_ck (s : State H) (x : Sync.Input H) (tag : Option H) : (s.post x tag).state.ck = s.ck := by
  unfold State.post
  have hf := holdPost_ck s x
  revert hf
  cases s.holdPost x with
  | consumed s' => intro hf; exact hf
  | pass s' => intro hf; simp only [HoldRule.state] at hf; rw [gate_ck]; exact hf

theorem fire_ck (s : State H) : s.fire.state.ck = s.ck := by
  unfold State.fire
  simp only [Stepped.then]
  have hr : ∀ t : State H, t.fireResume.state.ck = t.ck := by
    intro t; unfold State.fireResume
    split
    · split
      · dsimp only; split
        · rw [post_ck]; rfl
        · rfl
      · rfl
    · rfl
  rw [hr]
  unfold State.fireAll
  exact foldl_field State.ck _ _ (fun acc t => by simp only [Stepped.then, State.fireOne]; rw [post_ck]; rfl) _

theorem absorb_ck (s : State H) (ran : Option (Sync.Input H)) (effects : Array (Effect H)) :
    (s.absorb ran effects).state.config = s.config ∧ (s.absorb ran effects).state.glue.page.known = s.glue.page.known ∧
      (s.absorb ran effects).state.clock = s.clock := by
  have : (fun t : State H => (t.config, t.glue.page.known, t.clock)) (s.absorb ran effects).state =
      (fun t : State H => (t.config, t.glue.page.known, t.clock)) s := by
    unfold State.absorb
    apply arrayFoldl_field (fun t : State H => (t.config, t.glue.page.known, t.clock))
    intro acc e
    split
    · split
      · unfold State.absorbOne
        split
        · rfl
        · split <;> rfl
        · split <;> rfl
        · rfl
      · rfl
    · rfl
  simp only [Prod.mk.injEq] at this
  exact this

theorem withWake_ck (st : Stepped H) : st.withWake.state.ck = st.state.ck := by
  unfold Stepped.withWake; dsimp only; split <;> rfl

theorem priorityGlue_ck (s : State H) (e : Priority.Effect) : (s.priorityGlue e).state.ck = s.ck := by
  unfold State.priorityGlue; split <;> rfl

theorem stepPriority_ck (s : State H) (y : Priority.Input) : (s.stepPriority y).state.ck = s.ck := by
  unfold State.stepPriority; dsimp only
  rw [arrayFoldl_field State.ck (g := fun acc e => { state := (acc.state.priorityGlue e).state, effects := acc.effects ++ (acc.state.priorityGlue e).effects }) _
    (fun acc e => priorityGlue_ck acc.state e)]
  rfl

theorem withPage_stepPriority_ck (s : State H) (page : Page) (y : Priority.Input) (hk : page.known = s.glue.page.known) :
    ((s.withPage page).stepPriority y).state.ck = s.ck := by
  rw [stepPriority_ck]; simp only [State.ck, State.withPage, hk]

theorem refreshPending_ck (s : State H) (force : Bool) : (s.refreshPending force).state.ck = s.ck := by
  unfold State.refreshPending; split
  · rfl
  · dsimp only; split
    · exact withPage_stepPriority_ck _ _ _ rfl
    · rfl

theorem startChain_ck (s : State H) : s.startChain.state.ck = s.ck := by
  unfold State.startChain; dsimp only
  rw [stepPriority_ck]; rfl

theorem preScan_ck (s : State H) (e : Account.Effect H) : (s.preScan e).state.ck = s.ck := by
  unfold State.preScan; split
  · exact stepPriority_ck _ _
  · split
    · rfl
    · exact startChain_ck _
  · rfl
  · rfl

theorem preScanAll_ck (s : State H) (effects : Array (Account.Effect H)) : (s.preScanAll effects).state.ck = s.ck := by
  unfold State.preScanAll
  exact arrayFoldl_field State.ck (g := fun acc e => { state := (acc.state.preScan e).state, effects := acc.effects ++ (acc.state.preScan e).effects }) _
    (fun acc e => preScan_ck acc.state e) _

theorem glueOne_ck (s : State H) (e : Sync.Effect H) : (s.glueOne e).state.ck = s.ck := by
  cases e with
  | channels ce => simp only [State.glueOne]; split <;> rfl
  | priority pe => exact priorityGlue_ck _ _
  | account ae =>
    cases ae with
    | status st => simp only [State.glueOne, State.statusGlue]; split <;> rfl
    | _ => rfl
  | _ => rfl

theorem beforeRun_ck (s : State H) (x : Sync.Input H) : (s.beforeRun x).state.ck = s.ck := by
  unfold State.beforeRun; split
  · exact refreshPending_ck _ _
  · rfl

theorem preRun_ck (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    (s.preRun x effects).state.ck = s.ck := by
  unfold State.preRun; split
  · split
    · exact preScanAll_ck _ _
    · rfl
  · rfl

theorem afterRun_ck (s : State H) (x : Sync.Input H) : (s.afterRun x).state.ck = s.ck := by
  unfold State.afterRun; split
  · exact refreshPending_ck _ _
  · rfl
  · rfl

theorem stepNow_ck (s : State H) (x : Sync.Input H) : (s.stepNow x).state.ck = s.ck := by
  have g1 := beforeRun_ck s x
  have g3 := preRun_ck { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects
  have g4 := arrayFoldl_field State.ck
    (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    ((s.beforeRun x).state.stepMachine x).effects (fun acc e => glueOne_ck acc.state e)
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H)
  unfold State.stepNow
  dsimp only
  rw [afterRun_ck, g4]
  exact g3.trans g1

theorem dropNext_ck (s : State H) : s.dropNext.ck = s.ck := by
  unfold State.dropNext; split
  · rfl
  · split <;> rfl

theorem asRun_ck (s : State H) (x : Sync.Input H) : (s.asRun x).1.ck = s.ck := by
  unfold State.asRun; split <;> rfl

theorem run_ck (s : State H) : s.run.state.ck = s.ck := by
  unfold State.run
  split
  · simp only [Stepped.then]; exact fire_ck s
  · rw [stepNow_ck, asRun_ck, fire_ck, dropNext_ck]

theorem pace_ck (s : State H) (p : Posted H) : (s.pace p).state.ck = s.ck := by
  unfold State.pace; split
  · rfl
  · split <;> rfl

theorem launchRefresh_ck (s : State H) : s.launchRefresh.state.ck = s.ck := by
  unfold State.launchRefresh; split <;> rfl

theorem rearmByWall_ck (s : State H) : s.rearmByWall.state.ck = s.ck := by
  unfold State.rearmByWall
  rw [foldl_field State.ck _ _ (fun acc t => by
    split
    · split
      · simp only [Stepped.then, State.fireOne]; rw [post_ck]; rfl
      · rfl
    · rfl)]
  rfl

theorem flush_ck (s : State H) (slots : List Outbox.Slot) : (s.flush slots).state.ck = s.ck := by
  unfold State.flush
  rw [foldl_field State.ck _ _ (fun acc x => by
    split
    · simp only [Stepped.then, State.fireOne]; rw [post_ck]; rfl
    · rfl)]
  rfl

/-- Only the host's read of the first page marks the page read, and only on the main app's core. -/
theorem onHost_ck (s : State H) (x : HostInput H) :
    (s.onHost x).state.config = s.config ∧ (s.glue.page.known = true → (s.onHost x).state.glue.page.known = true) ∧
      ((s.onHost x).state.glue.page.known = true → s.glue.page.known = true ∨ s.isMainApp = true) ∧
      (s.onHost x).state.clock = s.clock ∧ (s.onHost x).state.glue.holdStart = s.glue.holdStart := by
  have same : ∀ t : State H, t.ck = s.ck → t.config = s.config ∧ (s.glue.page.known = true → t.glue.page.known = true) ∧
      (t.glue.page.known = true → s.glue.page.known = true ∨ s.isMainApp = true) ∧ t.clock = s.clock ∧
      t.glue.holdStart = s.glue.holdStart := by
    intro t ht
    simp only [State.ck, Prod.mk.injEq] at ht
    exact ⟨ht.1, fun h => ht.2.1 ▸ h, fun h => .inl (ht.2.1 ▸ h), ht.2.2.1, ht.2.2.2⟩
  have hl : ∀ t : State H, t.ck = s.ck → (if (!t.glue.launched) = true then
      { t with glue := { t.glue with launched := true, launchHold := t.isMainApp } } else t).ck = s.ck := by
    intro t ht; split
    · exact ht
    · exact ht
  cases x with
  | launched =>
    apply same
    unfold State.onHost; dsimp only
    rw [launchRefresh_ck, post_ck]
    cases hl' : s.glue.launched
    · simp only [hl', Bool.not_false, if_true, Bool.true_and]
      split
      · rw [post_ck]; rfl
      · rfl
    · simp only [hl', Bool.not_true, Bool.false_eq_true, if_false, Bool.false_and]
      rfl
  | storedStateRead b holes =>
    apply same
    show (s.onStoredStateRead b holes).state.ck = s.ck
    unfold State.onStoredStateRead; split <;> rfl
  | namedResets channels tops fromAccount =>
    apply same
    unfold State.onHost; dsimp only
    have h' : (if (fromAccount && s.isMainApp) = true then s.name channels tops else s).ck = s.ck := by
      split
      · unfold State.name; dsimp only; split <;> rfl
      · rfl
    split <;> split <;> first | exact h' | (rw [post_ck]; exact h')
  | owedResets channels =>
    apply same
    unfold State.onHost; dsimp only
    split
    · rfl
    · rw [post_ck]; rfl
  | pageCommitted commit tag positions =>
    apply same
    unfold State.onHost; dsimp only
    exact foldl_field State.ck (g := fun acc p => { state := (acc.state.pace p).state, effects := acc.effects ++ (acc.state.pace p).effects })
      _ (fun acc p => pace_ck acc.state p) _
  | firstPage entries holeAbove =>
    unfold State.onHost; dsimp only
    split
    · exact same s rfl
    · rename_i hm
      have hp := post_ck (((s.withPage { s.glue.page with store := entries, known := true, holeAbove }).rerank).withPage
        { ((s.withPage { s.glue.page with store := entries, known := true, holeAbove }).rerank).glue.page with
          lastPending := Priority.pendingAmong s.sync.channels
            ((s.withPage { s.glue.page with store := entries, known := true, holeAbove }).rerank).glue.page.channels })
        (.priority (.firstPage ((s.withPage { s.glue.page with store := entries, known := true, holeAbove }).rerank).glue.page.channels holeAbove
          (Priority.pendingAmong s.sync.channels ((s.withPage { s.glue.page with store := entries, known := true, holeAbove }).rerank).glue.page.channels))) none
      simp only [State.ck, Prod.mk.injEq] at hp
      simp only [Bool.not_eq_true'] at hm
      refine ⟨hp.1, fun _ => hp.2.1, fun _ => .inr (by simpa using hm), hp.2.2.1, hp.2.2.2⟩
  | firstPageChainEnd chain =>
    apply same
    unfold State.onHost; dsimp only
    split
    · rw [post_ck]
    · rfl
  | refreshEnabled => exact same _ (launchRefresh_ck _)
  | foreground =>
    apply same
    unfold State.onHost; dsimp only
    simp only [Stepped.then]
    rw [rearmByWall_ck]
    split
    · rw [post_ck]; rfl
    · rfl
  | wake => exact same s rfl
  | connected on => exact same s rfl
  | outboxFlush slots => exact same _ (flush_ck _ _)

/-! ### The priority machine knows a page only once the glue read one -/

/-- `t`'s priority machine knows a page only if `s`'s did, or `s`'s glue had read one. -/
def PK (s t : State H) : Prop :=
  t.sync.priority.known = true → s.sync.priority.known = true ∨ s.glue.page.known = true

theorem PK.ofSync {s t : State H} (h : t.sync.priority = s.sync.priority) : PK s t := fun hk => .inl (h ▸ hk)

theorem PK.trans {s t u : State H} (h1 : PK s t) (h2 : PK t u) (hk : t.glue.page.known = s.glue.page.known) : PK s u := by
  intro hu
  rcases h2 hu with h | h
  · exact h1 h
  · exact .inr (hk ▸ h)

theorem ck_known {s t : State H} (h : t.ck = s.ck) : t.glue.page.known = s.glue.page.known := by
  simp only [State.ck, Prod.mk.injEq] at h; exact h.2.1

theorem known_firstPage_step (q : Priority.State) (y : Priority.Input) (h : (q.step y).state.known = true) :
    q.known = true ∨ ∃ cs hole p, y = .firstPage cs hole p := by
  by_cases hy : ∃ cs hole p, y = .firstPage cs hole p
  · exact .inr hy
  · left
    rw [known_step q y (fun cs hole p he => hy ⟨cs, hole, p, he⟩)] at h
    exact h

theorem stepPriority_PK (s : State H) (y : Priority.Input)
    (hy : ∀ cs hole p, y = .firstPage cs hole p → s.glue.page.known = true) : PK s (s.stepPriority y).state := by
  intro hk
  rw [stepPriority_sync] at hk
  rcases known_firstPage_step _ y hk with h | ⟨cs, hole, p, he⟩
  · exact .inl h
  · exact .inr (hy cs hole p he)

theorem refreshPending_PK (s : State H) (force : Bool) : PK s (s.refreshPending force).state := by
  unfold State.refreshPending; split
  · exact PK.ofSync rfl
  · rename_i hc
    dsimp only; split
    · refine PK.trans (PK.ofSync rfl) (stepPriority_PK _ _ ?_) rfl
      intro _ _ _ _
      simp only [Bool.or_eq_true, Bool.not_eq_true'] at hc
      cases hkn : s.glue.page.known
      · simp [hkn] at hc
      · rfl
    · exact PK.ofSync rfl

theorem startChain_PK (s : State H) : PK s s.startChain.state := by
  unfold State.startChain; dsimp only
  exact PK.trans (PK.ofSync rfl) (stepPriority_PK _ _ (fun _ _ _ h => by cases h)) rfl

theorem preScan_PK (s : State H) (e : Account.Effect H) : PK s (s.preScan e).state := by
  unfold State.preScan; split
  · exact stepPriority_PK _ _ (fun _ _ _ h => by cases h)
  · split
    · exact PK.ofSync rfl
    · exact startChain_PK _
  · exact PK.ofSync rfl
  · exact PK.ofSync rfl

theorem foldl_PK {α : Type} (l : List α) (f : State H → α → Stepped H)
    (hf : ∀ t a, PK t (f t a).state ∧ (f t a).state.ck = t.ck) (acc : Stepped H) :
    PK acc.state (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state ∧
      (l.foldl (fun acc a => { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }) acc).state.ck = acc.state.ck := by
  induction l generalizing acc with
  | nil => exact ⟨PK.ofSync rfl, rfl⟩
  | cons a l ih =>
    have h1 := hf acc.state a
    have h2 := ih { state := (f acc.state a).state, effects := acc.effects ++ (f acc.state a).effects }
    exact ⟨PK.trans h1.1 h2.1 (ck_known h1.2), h2.2.trans h1.2⟩

theorem preScanAll_PK (s : State H) (effects : Array (Account.Effect H)) : PK s (s.preScanAll effects).state := by
  unfold State.preScanAll
  rw [← Array.foldl_toList]
  exact (foldl_PK _ (fun t e => t.preScan e) (fun t e => ⟨preScan_PK t e, preScan_ck t e⟩) _).1

theorem beforeRun_PK (s : State H) (x : Sync.Input H) : PK s (s.beforeRun x).state := by
  unfold State.beforeRun; split
  · exact refreshPending_PK _ _
  · exact PK.ofSync rfl

theorem preRun_PK (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) : PK s (s.preRun x effects).state := by
  unfold State.preRun; split
  · split
    · exact preScanAll_PK _ _
    · exact PK.ofSync rfl
  · exact PK.ofSync rfl

theorem afterRun_PK (s : State H) (x : Sync.Input H) : PK s (s.afterRun x).state := by
  unfold State.afterRun; split
  · exact refreshPending_PK _ _
  · exact PK.ofSync rfl
  · exact PK.ofSync rfl

theorem stepMachine_PK (s : State H) (x : Sync.Input H)
    (hx : ∀ cs hole p, x = .priority (.firstPage cs hole p) → s.glue.page.known = true) :
    PK s { s with sync := (s.stepMachine x).state } := by
  intro hk
  simp only at hk
  rw [stepMachine_state] at hk
  cases x with
  | priority y =>
    simp only [stepWith, Sync.State.step] at hk
    rcases known_firstPage_step _ y hk with h | ⟨cs, hole, p, he⟩
    · exact .inl h
    · exact .inr (hx cs hole p (by rw [he]))
  | refs y => exact .inl hk
  | _ => exact .inl hk

theorem stepNow_PK (s : State H) (x : Sync.Input H)
    (hx : ∀ cs hole p, x = .priority (.firstPage cs hole p) → s.glue.page.known = true) :
    PK s (s.stepNow x).state := by
  have g1 := beforeRun_PK s x
  have k1 := ck_known (beforeRun_ck s x)
  have g2 := stepMachine_PK (s.beforeRun x).state x (fun cs hole p h => k1 ▸ hx cs hole p h)
  have g3 := preRun_PK { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects
  have k3 := ck_known (preRun_ck { (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state } x
    ((s.beforeRun x).state.stepMachine x).effects)
  have g4 := foldl_PK ((s.beforeRun x).state.stepMachine x).effects.toList (fun t e => t.glueOne e)
    (fun t e => ⟨PK.ofSync (by rw [glueOne_sync]), glueOne_ck t e⟩)
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H)
  have g5 := afterRun_PK (List.foldl (fun acc a => { state := (acc.state.glueOne a).state, effects := acc.effects ++ (acc.state.glueOne a).effects })
    ({ state := ({ (s.beforeRun x).state with sync := ((s.beforeRun x).state.stepMachine x).state }.preRun x
      ((s.beforeRun x).state.stepMachine x).effects).state, effects := #[] } : Stepped H)
    ((s.beforeRun x).state.stepMachine x).effects.toList).state x
  unfold State.stepNow
  dsimp only
  rw [← Array.foldl_toList]
  exact PK.trans (PK.trans (PK.trans (PK.trans g1 g2 k1) g3 k1) g4.1 (k3.trans k1)) g5 ((ck_known g4.2).trans (k3.trans k1))

theorem asRun_firstPage (t : State H) (x : Sync.Input H) :
    ∀ cs hole p, (t.asRun x).2 = .priority (.firstPage cs hole p) → (t.asRun x).1.glue.page.known = true ∨
      x = .priority (.firstPage cs hole p) ∧ False := by
  intro cs hole p h
  unfold State.asRun at h ⊢
  split at h
  · left
    simp only [State.pageReport] at h ⊢
    split at h
    · assumption
    · cases h
  · left
    simp only [State.pageReport] at h ⊢
    split at h
    · assumption
    · cases h
  · rename_i hn1 hn2
    exfalso; subst h; exact hn1 _ _ _ rfl

theorem run_PK (s : State H) : PK s s.run.state := by
  unfold State.run
  split
  · exact PK.ofSync (by simp only [Stepped.then]; rw [fire_sync])
  · rename_i p hn
    have hk : ((s.dropNext.fire).state.asRun p.input).1.glue.page.known = s.glue.page.known := by
      have := asRun_ck s.dropNext.fire.state p.input
      rw [ck_known this, ck_known (fire_ck _), ck_known (dropNext_ck _)]
    refine PK.trans (PK.ofSync ?_) (stepNow_PK _ _ ?_) hk
    · rw [asRun_sync, fire_sync, dropNext_sync]
    · intro cs hole q h
      rcases asRun_firstPage _ _ cs hole q h with h' | ⟨_, h'⟩
      · exact h'
      · exact h'.elim

/-- The priority machine knows a page only once the glue read one, and the glue reads one only on the main app's core. -/
def KnownOk (s : State H) : Prop :=
  (s.sync.priority.known = true → s.glue.page.known = true) ∧ (s.glue.page.known = true → s.isMainApp = true)

theorem knownOk_step (s : State H) (c : Clock) (i : Input H) (h : KnownOk s) : KnownOk (s.step c i).state := by
  unfold State.step
  dsimp only
  have ht : ∀ (ran : Option (Sync.Input H)) (st : Stepped H), KnownOk st.state →
      KnownOk ((st.state.absorb ran st.effects).withWake).state := by
    intro ran st hs
    have hw := withWake_ck (st.state.absorb ran st.effects)
    simp only [State.ck, Prod.mk.injEq] at hw
    have ha := absorb_ck st.state ran st.effects
    have hsy : ((st.state.absorb ran st.effects).withWake).state.sync = st.state.sync := by rw [withWake_sync, absorb_sync]
    refine ⟨fun hk => ?_, fun hk => ?_⟩
    · rw [hw.2.1, ha.2.1]; exact hs.1 (by rw [← hsy]; exact hk)
    · simp only [State.isMainApp, hw.1, ha.1]; exact hs.2 (by rw [← ha.2.1, ← hw.2.1]; exact hk)
  apply ht
  have hT : KnownOk (s.takeClock c) := h
  cases i with
  | post x tag =>
    simp only [State.stepInput, Stepped.then]
    have hc := (fire_ck _).trans (post_ck (s.takeClock c) x (some tag))
    simp only [State.ck, Prod.mk.injEq] at hc
    have hsy : ((s.takeClock c).post x (some tag)).state.fire.state.sync = (s.takeClock c).sync := by rw [fire_sync, post_sync]
    refine ⟨fun hk => ?_, fun hk => ?_⟩
    · rw [hc.2.1]; exact hT.1 (by rw [← hsy]; exact hk)
    · simp only [State.isMainApp, hc.1]; exact hT.2 (by rw [← hc.2.1]; exact hk)
  | host x =>
    simp only [State.stepInput, Stepped.then]
    have hf := fire_ck ((s.takeClock c).onHost x).state
    simp only [State.ck, Prod.mk.injEq] at hf
    obtain ⟨hcfg, hmono, hnew, _, _⟩ := onHost_ck (s.takeClock c) x
    have hsy : ((s.takeClock c).onHost x).state.fire.state.sync = (s.takeClock c).sync := by rw [fire_sync, onHost_sync]
    refine ⟨fun hk => ?_, fun hk => ?_⟩
    · rw [hf.2.1]; exact hmono (hT.1 (by rw [← hsy]; exact hk))
    · simp only [State.isMainApp, hf.1, hcfg]
      rcases hnew (by rw [← hf.2.1]; exact hk) with h' | h'
      · exact hT.2 h'
      · exact h'
  | run =>
    simp only [State.stepInput]
    have hc := run_ck (s.takeClock c)
    simp only [State.ck, Prod.mk.injEq] at hc
    refine ⟨fun hk => ?_, fun hk => ?_⟩
    · rw [hc.2.1]
      rcases run_PK (s.takeClock c) hk with h' | h'
      · exact hT.1 h'
      · exact h'
    · simp only [State.isMainApp, hc.1]; exact hT.2 (by rw [← hc.2.1]; exact hk)

theorem knownOk_reaches {cfg : Config} {s : State H} (h : Reaches cfg s) : KnownOk s := by
  induction h with
  | initial => exact ⟨fun h => by simp [initial, Priority.initial] at h, fun h => by simp [initial] at h⟩
  | step c i _ ih => exact knownOk_step _ c i ih

/-! ### A run's report -/

theorem glueOne_report (s : State H) (e : Sync.Effect H) (h : Reported (s.glueOne e).effects) :
    e = .priority (.status .chatListCurrent) := by
  cases e with
  | priority pe => rw [priorityGlue_report s pe h]
  | channels ce =>
    exfalso
    simp only [State.glueOne] at h
    split at h
    · simp [Reported] at h
    · simp only [Reported, glueEffects] at h
      split at h <;> simp_all [reportEffect, MachineEffect.of]
  | account ae =>
    exfalso
    cases ae with
    | status st =>
      simp only [State.glueOne, State.statusGlue] at h
      split at h
      · simp [Reported, reportEffect] at h
      · simp only [Reported, reportEffect, Array.toList_append, List.mem_append, List.mem_map] at h
        rcases h with h | ⟨_, _, h⟩
        · simp at h
        · cases h
    | endChain t ev =>
      simp only [State.glueOne, glueEffects, Reported, reportEffect, Array.toList_append, List.mem_append] at h
      rcases h with h | h
      · simp at h
      · split at h <;> simp at h
    | _ => simp [State.glueOne, glueEffects, Reported, reportEffect, MachineEffect.of] at h
  | _ => exfalso; simp [State.glueOne, glueEffects, Reported, reportEffect, MachineEffect.of] at h

theorem preScan_noReport (s : State H) (e : Account.Effect H) : ¬ Reported (s.preScan e).effects := by
  intro h
  unfold State.preScan at h
  split at h
  · exact no_report _ _ (.inr (.inl rfl)) (stepPriority_report _ _ h)
  · split at h
    · simp [Reported, State.unchanged] at h
    · unfold State.startChain at h; dsimp only at h
      rcases reported_append h with h | h
      · rcases reported_append h with h | h
        · simp [Reported, reportEffect] at h
        · exact no_report _ _ (.inl rfl) (stepPriority_report _ _ h)
      · split at h <;> simp [Reported, reportEffect] at h
  · simp [Reported, State.unchanged] at h
  · simp [Reported, State.unchanged] at h

theorem preRun_noReport (s : State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    ¬ Reported (s.preRun x effects).effects := by
  intro h
  unfold State.preRun at h
  split at h
  · split at h
    · unfold State.preScanAll at h
      rw [← Array.foldl_toList] at h
      rcases foldl_reported _ (fun t e => t.preScan e) _ h with h' | ⟨e, _, t, ht⟩
      · simp [Reported, State.unchanged] at h'
      · exact preScan_noReport t e ht
    · simp [Reported, State.unchanged] at h
  · simp [Reported, State.unchanged] at h

theorem handBack_noReport (s : State H) : ¬ Reported s.handBack.effects := by
  intro h
  simp only [Reported, reportEffect, State.handBack, Array.toList_map, List.mem_map] at h
  obtain ⟨_, _, h⟩ := h; cases h

theorem glueOne_page (s : State H) (e : Sync.Effect H) : (s.glueOne e).state.glue.page = s.glue.page := by
  cases e with
  | channels ce => simp only [State.glueOne]; split <;> rfl
  | priority pe => exact priorityGlue_page _ _
  | account ae =>
    cases ae with
    | status st => simp only [State.glueOne, State.statusGlue]; split <;> rfl
    | _ => rfl
  | _ => rfl

/-- What a run's input says of the page (`asRun`'s): a first page is the glue's read page with its work now; a report
of work is of a page not read yet. -/
def XOk (t : State H) : Sync.Input H → Prop
  | .priority (.firstPage cs hole p) => t.glue.page.known = true ∧ cs = t.glue.page.channels ∧
      hole = t.glue.page.holeAbove ∧ p = Priority.pendingAmong t.sync.channels cs
  | .priority (.pending _) => t.glue.page.known = false
  | _ => True

theorem asRun_XOk (t : State H) (x : Sync.Input H) : XOk (t.asRun x).1 (t.asRun x).2 := by
  cases x with
  | priority y =>
    cases y with
    | firstPage cs hole p =>
      simp only [State.asRun, State.pageReport]
      split
      · rename_i hk; exact ⟨hk, rfl, rfl, rfl⟩
      · rename_i hk; simp only [XOk, State.withPage]; simpa using hk
    | pending p =>
      simp only [State.asRun, State.pageReport]
      split
      · rename_i hk; exact ⟨hk, rfl, rfl, rfl⟩
      · rename_i hk; simp only [XOk, State.withPage]; simpa using hk
    | _ => trivial
  | _ => trivial

theorem refreshPending_true (s : State H) (hm : s.isMainApp = true) (hk : s.glue.page.known = true) :
    (s.refreshPending true).state.sync = { s.sync with priority :=
      (s.sync.priority.step (.firstPage s.glue.page.channels s.glue.page.holeAbove
        (Priority.pendingAmong s.sync.channels s.glue.page.channels))).state } ∧
    (s.refreshPending true).state.glue.page.channels = s.glue.page.channels ∧
    (s.refreshPending true).state.glue.page.holeAbove = s.glue.page.holeAbove ∧
    (s.refreshPending true).state.glue.page.known = s.glue.page.known := by
  unfold State.refreshPending
  rw [if_neg (by simp [hm, hk])]
  dsimp only
  rw [if_pos (by simp)]
  refine ⟨stepPriority_sync _ _, ?_, ?_, ?_⟩ <;> rw [stepPriority_page] <;> rfl

theorem refreshPending_skip (s : State H) (h : ¬ (s.isMainApp = true ∧ s.glue.page.known = true)) :
    s.refreshPending true = s.unchanged := by
  unfold State.refreshPending
  rw [if_pos]
  cases hm : s.isMainApp <;> cases hk : s.glue.page.known <;> simp_all

theorem foldGlue_report (l : List (Sync.Effect H)) (acc : Stepped H)
    (h : Reported (l.foldl (fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects }) acc).effects)
    (h0 : ¬ Reported acc.effects) : Sync.Effect.priority (.status .chatListCurrent) ∈ l := by
  rcases foldl_reported l (fun t e => t.glueOne e) acc h with h' | ⟨e, he, t, ht⟩
  · exact absurd h' h0
  · rw [glueOne_report t e ht] at he; exact he

theorem stepNow_sound_channels (t : State H) (y : Channels.Input H) (h : Reported (t.stepNow (.channels y)).effects) :
    Sound (t.stepNow (.channels y)).state := by
  unfold State.stepNow at h ⊢
  simp only [State.beforeRun, State.preRun, State.afterRun, State.unchanged] at h ⊢
  rw [← Array.foldl_toList] at h ⊢
  rcases reported_append h with h | ha
  · exfalso
    rcases reported_append h with h | hg
    · rcases reported_append h with h | h <;> simp [Reported] at h
    · have hmem := foldGlue_report _ _ hg (by simp [Reported])
      simp only [State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map] at hmem
      obtain ⟨_, _, h⟩ := hmem; cases h
  · exact refreshPending_sound _ _ ha

/-- A priority run's machines and page: its machine stepped after `beforeRun`, the page `beforeRun`'s. -/
theorem stepNow_priority_state (t : State H) (y : Priority.Input) :
    (t.stepNow (.priority y)).state.sync = { (t.beforeRun (.priority y)).state.sync with
      priority := ((t.beforeRun (.priority y)).state.sync.priority.step y).state } ∧
    (t.stepNow (.priority y)).state.glue.page = (t.beforeRun (.priority y)).state.glue.page := by
  unfold State.stepNow
  simp only [State.preRun, State.unchanged]
  rw [← Array.foldl_toList]
  have hs := foldl_field (fun u : State H => u.sync)
    (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    ((t.beforeRun (.priority y)).state.stepMachine (.priority y)).effects.toList (fun acc e => glueOne_sync acc.state e)
    { state := { (t.beforeRun (.priority y)).state with sync := ((t.beforeRun (.priority y)).state.stepMachine (.priority y)).state },
      effects := #[] }
  have hp := foldl_field (fun u : State H => u.glue.page)
    (g := fun acc e => { state := (acc.state.glueOne e).state, effects := acc.effects ++ (acc.state.glueOne e).effects })
    ((t.beforeRun (.priority y)).state.stepMachine (.priority y)).effects.toList (fun acc e => glueOne_page acc.state e)
    { state := { (t.beforeRun (.priority y)).state with sync := ((t.beforeRun (.priority y)).state.stepMachine (.priority y)).state },
      effects := #[] }
  simp only at hs hp
  unfold State.afterRun
  split
  · rename_i hc; cases hc
  · simp only [State.handBack, State.withKept]; exact ⟨hs, hp⟩
  · exact ⟨hs, hp⟩

/-- A priority run's report: in `beforeRun`'s report of the page, or its machine's own step. -/
theorem stepNow_priority_report (t : State H) (y : Priority.Input) (h : Reported (t.stepNow (.priority y)).effects) :
    Reported (t.beforeRun (.priority y)).effects ∨
      Priority.Effect.status .chatListCurrent ∈ ((t.beforeRun (.priority y)).state.sync.priority.step y).effects := by
  unfold State.stepNow at h
  simp only [State.preRun, State.unchanged] at h
  rw [← Array.foldl_toList] at h
  rcases reported_append h with h | ha
  · rcases reported_append h with h | hg
    · rcases reported_append h with h | h
      · exact .inl h
      · simp [Reported] at h
    · right
      have hmem := foldGlue_report _ _ hg (by simp [Reported])
      simp only [State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map] at hmem
      obtain ⟨e, he, heq⟩ := hmem
      cases heq
      simpa using he
  · exfalso
    unfold State.afterRun at ha
    split at ha
    · rename_i hc; cases hc
    · exact handBack_noReport _ ha
    · simp [Reported, State.unchanged] at ha

theorem firstPage_fields (q : Priority.State) (cs : List ChannelId) (hole : Bool) (p : List ChannelId)
    (hk : q.policy.kind = .mainApp) :
    (q.step (.firstPage cs hole p)).state.firstPage = cs ∧ (q.step (.firstPage cs hole p)).state.pending = p ∧
      (q.step (.firstPage cs hole p)).state.holeAbove = hole := by
  have hf := Priority.step_firstPageInput q cs hole p hk
  refine ⟨hf.1, hf.2, ?_⟩
  simp only [Priority.State.step, hk, Priority.State.stepMain]
  exact (Priority.settle_fields _).2.2.2.2.1

/-- A chain's end, reported current: the chain committed and the page's fields as before it. -/
theorem chainEnded_reported (q : Priority.State)
    (h : Priority.Effect.status .chatListCurrent ∈ (q.step .chainEnded).effects) :
    q.policy.kind = .mainApp ∧ (q.step .chainEnded).state.committed = true ∧ q.known = true ∧ q.holeAbove = false ∧
      ∀ c ∈ q.firstPage, c ∉ q.pending := by
  rcases stepMain_none_or q .chainEnded with ⟨e, hk⟩ | e
  · have hc := (Priority.chatListCurrent_reported q _ h).1
    rw [e] at hc ⊢
    simp only [Priority.State.stepMain] at hc ⊢
    have hs := Priority.settle_fields { q with committed := true }
    simp only [Priority.State.current, Bool.and_eq_true, Bool.not_eq_true', List.all_eq_true] at hc
    obtain ⟨⟨⟨hcm, hkn⟩, hho⟩, hall⟩ := hc
    refine ⟨hk, hcm, ?_, ?_, ?_⟩
    · rw [hs.2.2.2.1] at hkn; exact hkn
    · rw [hs.2.2.2.2.1] at hho; exact hho
    · intro c hcs
      have := hall c (by rw [hs.1]; exact hcs)
      rw [hs.2.1] at this
      simpa using this
  · rw [e] at h; simp [Priority.Stepped.none] at h

theorem committed_chainEnded (q : Priority.State) (h : q.committed = true) : (q.step .chainEnded).state.committed = true := by
  rcases stepMain_none_or q .chainEnded with ⟨e, _⟩ | e <;> rw [e]
  · exact (Priority.settle_fields _).2.2.1
  · exact h

theorem stepNow_sound_priority (t : State H) (y : Priority.Input) (hk : KnownOk t) (hx : XOk t (.priority y))
    (h : Reported (t.stepNow (.priority y)).effects) : Sound (t.stepNow (.priority y)).state := by
  obtain ⟨hsync, hpage⟩ := stepNow_priority_state t y
  have hr := stepNow_priority_report t y h
  unfold Sound
  rw [hsync, hpage]
  simp only
  cases y with
  | chainEnded =>
    rcases hr with hb | hst
    · have hs := refreshPending_sound t true hb
      exact ⟨committed_chainEnded _ hs.1, hs.2.1, hs.2.2.1, hs.2.2.2⟩
    · obtain ⟨hpk, hcm, hkn, hho, hall⟩ := chainEnded_reported _ hst
      by_cases hmk : t.isMainApp = true ∧ t.glue.page.known = true
      · obtain ⟨e1, e2, e3, e4⟩ := refreshPending_true t hmk.1 hmk.2
        simp only [State.beforeRun] at hpk hcm hkn hho hall ⊢
        rw [e1] at hpk hcm hkn hho hall ⊢
        simp only at hpk hcm hkn hho hall ⊢
        have hpol : t.sync.priority.policy.kind = .mainApp := by rw [← Priority.step_policy]; exact hpk
        obtain ⟨f1, f2, f3⟩ := firstPage_fields t.sync.priority t.glue.page.channels t.glue.page.holeAbove
          (Priority.pendingAmong t.sync.channels t.glue.page.channels) hpol
        rw [f1, f2] at hall
        rw [f3] at hho
        refine ⟨hcm, ?_, ?_, ?_⟩
        · rw [e4]; exact hmk.2
        · rw [e3]; exact hho
        · intro c hc
          rw [e2] at hc
          exact not_pendingAmong _ _ c hc (hall c hc)
      · exfalso
        simp only [State.beforeRun] at hkn
        rw [refreshPending_skip t hmk] at hkn
        simp only [State.unchanged] at hkn
        have hgk := hk.1 hkn
        exact hmk ⟨hk.2 hgk, hgk⟩
  | firstPage cs hole p =>
    obtain ⟨hgk, hcs, hhole, hp⟩ := hx
    rcases hr with hb | hst
    · simp [State.beforeRun, State.unchanged, Reported] at hb
    · simp only [State.beforeRun, State.unchanged] at hst ⊢
      subst hcs hhole hp
      obtain ⟨hcm, hh, hall⟩ := firstPage_reported _ _ _ _ hst
      refine ⟨hcm, hgk, hh, ?_⟩
      intro c hc
      exact not_pendingAmong _ _ c hc (hall c hc)
  | pending p =>
    exfalso
    rcases hr with hb | hst
    · simp [State.beforeRun, State.unchanged, Reported] at hb
    · simp only [State.beforeRun, State.unchanged] at hst
      have hc := (Priority.chatListCurrent_reported _ _ hst).1
      simp only [Priority.State.current, Bool.and_eq_true] at hc
      have hkn := hc.1.1.2
      rw [known_step _ _ (fun _ _ _ h => by cases h)] at hkn
      have := hk.1 hkn
      simp only [XOk] at hx
      rw [hx] at this; cases this
  | chainStarted =>
    exfalso
    rcases hr with hb | hst
    · simp [State.beforeRun, State.unchanged, Reported] at hb
    · exact no_report _ _ (.inl rfl) hst
  | idle =>
    exfalso
    rcases hr with hb | hst
    · simp [State.beforeRun, State.unchanged, Reported] at hb
    · exact no_report _ _ (.inr (.inl rfl)) hst
  | timerFired tk =>
    exfalso
    rcases hr with hb | hst
    · simp [State.beforeRun, State.unchanged, Reported] at hb
    · exact no_report _ _ (.inr (.inr ⟨tk, rfl⟩)) hst

theorem stepNow_noReport_other (t : State H) (x : Sync.Input H) (hc : ∀ y, x ≠ .channels y) (hp : ∀ y, x ≠ .priority y) :
    ¬ Reported (t.stepNow x).effects := by
  intro h
  have hpri : isPriority x = false := by
    cases x with
    | priority y => exact absurd rfl (hp y)
    | _ => rfl
  unfold State.stepNow at h
  rw [beforeRun_other t x hpri] at h
  simp only [State.unchanged] at h
  rw [← Array.foldl_toList] at h
  rcases reported_append h with h | ha
  · rcases reported_append h with h | hg
    · rcases reported_append h with h | h
      · simp [Reported] at h
      · exact preRun_noReport _ _ _ h
    · have hmem := foldGlue_report _ _ hg (by simp [Reported])
      cases x with
      | channels y => exact hc y rfl
      | priority y => exact hp y rfl
      | _ =>
        simp only [State.stepMachine, Sync.State.step, Array.toList_map, List.mem_map] at hmem
        obtain ⟨_, _, h⟩ := hmem; cases h
  · unfold State.afterRun at ha
    split at ha
    · rename_i y; exact hc y rfl
    · exact hp _ rfl
    · simp [Reported, State.unchanged] at ha

theorem XOk.ofSame {t u : State H} {x : Sync.Input H} (h : XOk t x) (hs : u.sync = t.sync) (hp : u.glue.page = t.glue.page) :
    XOk u x := by
  unfold XOk at h ⊢
  split
  · rename_i cs hole p
    simp only at h
    rw [hp, hs]; exact h
  · rw [hp]; exact h
  · trivial

theorem KnownOk.ofSame {t u : State H} (h : KnownOk t) (hs : u.sync = t.sync) (hc : u.ck = t.ck) : KnownOk u := by
  simp only [State.ck, Prod.mk.injEq] at hc
  refine ⟨fun hk => ?_, fun hk => ?_⟩
  · rw [hc.2.1]; exact h.1 (by rw [← hs]; exact hk)
  · simp only [State.isMainApp, hc.1]; exact h.2 (by rw [← hc.2.1]; exact hk)

theorem run_sound (s : State H) (hk : KnownOk s) (h : Reported s.run.effects) : Sound s.run.state := by
  unfold State.run at h ⊢
  split at h
  · exfalso
    simp only [Stepped.then] at h
    exact not_reported_glue (GlueOnly.append (fire_glue s) (moreIf_glue _)) h
  · rename_i p hn
    dsimp only at h ⊢
    rcases reported_append h with h | h
    · rcases reported_append h with h | h
      · exact absurd h (not_reported_glue (fire_glue _))
      · have hk' : KnownOk (s.dropNext.fire.state.asRun p.input).1 := by
          apply KnownOk.ofSame hk
          · rw [asRun_sync, fire_sync, dropNext_sync]
          · rw [asRun_ck, fire_ck, dropNext_ck]
        have hx := asRun_XOk s.dropNext.fire.state p.input
        generalize (s.dropNext.fire.state.asRun p.input) = r at h hk' hx ⊢
        obtain ⟨t, x⟩ := r
        simp only at h hk' hx ⊢
        cases x with
        | channels y => exact stepNow_sound_channels t y h
        | priority y => exact stepNow_sound_priority t y hk' hx h
        | _ => exact absurd h (stepNow_noReport_other _ _ (fun _ h => by cases h) (fun _ h => by cases h))
    · exact absurd h (not_reported_glue (moreIf_glue _))

/-- status_sound: a step reports `chatListCurrent` only when, after it, the chain committed, the page was read with no
hole above it, and none of the page's channels has work in the channel machine. The page's channels are
`rankedFirstPage`'s, which leaves out a named channel whose top the commit stored (layer 238's `ChannelTop.stored`): its
reset is not waited for. -/
theorem one_status_sound {cfg : Config} {s : State H} (h : Reaches cfg s) (c : Clock) (i : Input H)
    (hr : Effect.machine (.priority (.status .chatListCurrent)) ∈ (s.step c i).effects.toList) :
    (s.step c i).state.sync.priority.committed = true ∧ (s.step c i).state.glue.page.known = true ∧
      (s.step c i).state.glue.page.holeAbove = false ∧
      ∀ ch ∈ (s.step c i).state.glue.page.channels, Priority.channelHasWork ((s.step c i).state.sync.channels.get ch) = false := by
  have hk := knownOk_reaches h
  have hwake : ∀ st : Stepped H, Reported st.withWake.effects → Reported st.effects := by
    intro st hw
    unfold Stepped.withWake at hw; dsimp only at hw
    split at hw
    · exact hw
    · simp only [Reported, Array.toList_push, List.mem_append, List.mem_singleton] at hw
      rcases hw with hw | hw
      · exact hw
      · simp [reportEffect] at hw
  unfold State.step at hr ⊢
  dsimp only at hr ⊢
  have hr' := absorb_sub _ _ _ _ (hwake _ hr)
  have hsync : ∀ (ran : Option (Sync.Input H)) (st : Stepped H), ((st.state.absorb ran st.effects).withWake).state.sync = st.state.sync :=
    fun ran st => by rw [withWake_sync, absorb_sync]
  have hpg : ∀ (ran : Option (Sync.Input H)) (st : Stepped H), ((st.state.absorb ran st.effects).withWake).state.glue.page = st.state.glue.page := by
    intro ran st
    have h1 : ((st.state.absorb ran st.effects).withWake).state.glue.page = (st.state.absorb ran st.effects).state.glue.page := by
      unfold Stepped.withWake; dsimp only; split <;> rfl
    rw [h1]
    unfold State.absorb
    apply arrayFoldl_field (fun t : State H => t.glue.page)
    intro acc e
    split
    · split
      · unfold State.absorbOne
        split
        · rfl
        · split <;> rfl
        · split <;> rfl
        · rfl
      · rfl
    · rfl
  cases i with
  | post x tag =>
    exfalso
    simp only [State.stepInput] at hr'
    exact not_reported_glue (then_glue _ _ (post_glue _ _ _) (fun t => fire_glue t)) hr'
  | host x =>
    exfalso
    simp only [State.stepInput] at hr'
    exact not_reported_glue (then_glue _ _ (onHost_glue _ _) (fun t => fire_glue t)) hr'
  | run =>
    simp only [State.stepInput] at hr' ⊢
    have hs := run_sound (s.takeClock c) hk hr'
    rw [hsync, hpg]
    exact hs

end SyncCore.One
