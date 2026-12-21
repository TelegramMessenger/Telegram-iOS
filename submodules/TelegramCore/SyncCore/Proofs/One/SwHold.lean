import Proofs.One.SwPri

/-!
The hold's invariant of every reachable one world (phase C4c, Task 7): the cap's (`RInv`, `Released.lean`), the first
launch's hold only beside the priority machine's (`LH`), and the glue's work the priority machine's alone (`SwPri.lean`).
An M3 move's glue (`mainGlue`, `startOthers`, `settle`) moves the priority machine by its own steps, keeps the clock, the
inbox and the timers, and arms each cap it starts; the host's steps are the one step's (`step_RInv`).
-/

namespace Proofs

open Model SyncCore SyncCore.One

variable {H : Type}

/-! ### A stretch of glue between two steps' tails -/

theorem Glued.then {s : One.State H} {a : One.Stepped H} {b : One.State H → One.Stepped H} (ha : Glued s a)
    (hb : ∀ t, Glued t (b t)) : Glued s (a.then b) := by
  intro hc
  have h1 := ha hc
  have h2 := hb a.state h1.2.1
  simp only [One.Stepped.then]
  exact ⟨TT.trans h1.1 h2.1 h1.2.2, h2.2.1, h2.2.2.trans h1.2.2⟩

theorem Glued.ofSame {s s' : One.State H} {st : One.Stepped H} (hs : s'.sync = s.sync) (hc : s'.config = s.config)
    (h : Glued s' st) : Glued s st := by
  intro hcap
  have := h (CapOk.ofSame hcap (by rw [hs]) hc)
  refine ⟨fun u hu => ?_, this.2.1, this.2.2.trans hc⟩
  rcases this.1 u hu with h' | ⟨m, hm, hmc⟩
  · exact .inl (hs ▸ h')
  · exact .inr ⟨m, hm, hmc.trans (by rw [hc])⟩

theorem afterMachine_glued (s : One.State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    Glued s (s.afterMachine x effects) := by
  intro hc
  have g3 := preRun_glued s x effects hc
  have g4 := foldGlued effects.toList (fun t e => t.glueOne e)
    (fun t e => Glued.same (glueOne_sync t e) (ck_config (glueOne_ck t e)))
    ({ state := (s.preRun x effects).state, effects := #[] } : One.Stepped H) g3.2.1
  have g5 := afterRun_glued _ x g4.2.1
  unfold One.State.afterMachine
  dsimp only
  rw [← Array.foldl_toList]
  refine ⟨?_, g5.2.1, g5.2.2.trans (g4.2.2.trans g3.2.2)⟩
  have t1 := TT.trans g3.1 g4.1 g3.2.2
  have t2 := TT.trans t1 g5.1 (g4.2.2.trans g3.2.2)
  simpa [Array.append_assoc] using t2

theorem launchGlue_glued (s : One.State H) : Glued s s.launchGlue := by
  unfold One.State.launchGlue
  exact Glued.ofSame (s' := ({ s with glue := { s.glue with launched := true, launchHold := s.isMainApp } } : One.State H))
    rfl rfl (stepNow_glued _ _)

theorem onStoredStateRead_config (s : One.State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    (s.onStoredStateRead b holes).state.config = s.config := by
  unfold One.State.onStoredStateRead; split <;> rfl

theorem onStoredStateRead_launchHold' (s : One.State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    (s.onStoredStateRead b holes).state.glue.launchHold = s.glue.launchHold := by
  unfold One.State.onStoredStateRead; split <;> rfl

theorem onStoredStateRead_clock (s : One.State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    (s.onStoredStateRead b holes).state.clock = s.clock := by
  unfold One.State.onStoredStateRead; split <;> rfl

theorem onStoredStateRead_glued (s : One.State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    Glued s (s.onStoredStateRead b holes) := by
  have hs := onStoredStateRead_sync s b holes
  have hc := onStoredStateRead_config s b holes
  revert hs hc
  generalize s.onStoredStateRead b holes = st
  intro hs hc
  exact Glued.same (E := st.effects) (t := st.state) hs hc

/-- The inbox and the timers as they were. -/
def Framed (s t : One.State H) : Prop := t.glue.pending = s.glue.pending ∧ t.glue.timers = s.glue.timers

theorem Framed.trans {s t u : One.State H} (h1 : Framed s t) (h2 : Framed t u) : Framed s u :=
  ⟨h2.1.trans h1.1, h2.2.trans h1.2⟩

theorem afterMachine_framed (s : One.State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) :
    Framed s (s.afterMachine x effects).state := by
  have := afterMachine_frame s x effects
  simp only [One.State.frame, Prod.mk.injEq] at this
  exact ⟨this.1, this.2.1⟩

theorem launchGlue_framed (s : One.State H) : Framed s s.launchGlue.state := by
  unfold One.State.launchGlue
  have := stepNow_frame ({ s with glue := { s.glue with launched := true, launchHold := s.isMainApp } } : One.State H)
    (.priority .chainStarted)
  simp only [One.State.frame, Prod.mk.injEq] at this
  exact ⟨this.1, this.2.1⟩

theorem onStoredStateRead_framed (s : One.State H) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    Framed s (s.onStoredStateRead b holes).state := by
  unfold One.State.onStoredStateRead; split
  · exact ⟨rfl, rfl⟩
  · exact ⟨rfl, rfl⟩

theorem afterMachine_LH (s : One.State H) (x : Sync.Input H) (effects : Array (Sync.Effect H)) (h : LH s) :
    LH (s.afterMachine x effects).state := by
  unfold One.State.afterMachine
  dsimp only
  apply afterRun_LH
  rw [← Array.foldl_toList]
  exact glueFold_LH _ _ (.inl (preRun_LH s x effects h))

/-- The first launch's `chainStarted`, run at once: the priority machine holds. -/
theorem launchGlue_held (s : One.State H) (hk : s.sync.priority.policy.kind = .mainApp) :
    s.launchGlue.state.sync.priority.held = true := by
  unfold One.State.launchGlue
  rw [(stepNow_priority_state _ _).1]
  simp only [One.State.beforeRun, One.State.unchanged]
  rw [Priority.step_main _ _ hk]
  exact (Priority.onChainStarted_fields _).2.2.2.2

theorem onStoredStateRead_LH (s : One.State H) (b : Bool) (holes : Option (Array ChatList.Hole)) (h : LH s) :
    LH (s.onStoredStateRead b holes).state :=
  LH.ofSame h (by rw [onStoredStateRead_sync]) (onStoredStateRead_launchHold' s b holes)

/-! ### A move's glue, bundled -/

/-- A stretch of glue from `v`: the priority machine moved by its own steps with its caps tracked, the config, the
page's knowledge, the clock and the hold's start kept, the inbox and the timers as they were, the refresh flag kept. -/
structure Stretch (v : One.State Unit) (st : One.Stepped Unit) : Prop where
  glued : Glued v st
  ck : st.state.ck = v.ck
  framed : Framed v st.state
  moves : Moves v.sync st.state.sync
  rl : st.state.glue.refreshLaunched = v.glue.refreshLaunched

theorem Stretch.unchanged (v : One.State Unit) : Stretch v v.unchanged :=
  ⟨Glued.same rfl rfl, rfl, ⟨rfl, rfl⟩, Moves.refl _, rfl⟩

theorem Stretch.then {v : One.State Unit} {a : One.Stepped Unit} {b : One.State Unit → One.Stepped Unit}
    (ha : Stretch v a) (hb : ∀ t, Stretch t (b t)) : Stretch v (a.then b) := by
  have h2 := hb a.state
  refine ⟨Glued.then ha.glued (fun t => (hb t).glued), ?_, ?_, ?_, ?_⟩
  · simp only [One.Stepped.then]; exact h2.ck.trans ha.ck
  · simp only [One.Stepped.then]; exact ha.framed.trans h2.framed
  · simp only [One.Stepped.then]; exact ha.moves.trans h2.moves
  · simp only [One.Stepped.then]; exact h2.rl.trans ha.rl

theorem afterMachine_stretch (s : One.State Unit) (x : Sync.Input Unit) (effects : Array (Sync.Effect Unit)) :
    Stretch s (s.afterMachine x effects) :=
  ⟨afterMachine_glued _ _ _, (afterMachine_PK s x effects).2, afterMachine_framed _ _ _, afterMachine_moves _ _ _,
    afterMachine_rl _ _ _⟩

theorem launchGlue_stretch (s : One.State Unit) : Stretch s s.launchGlue :=
  ⟨launchGlue_glued _, (launchGlue_PK s).2, launchGlue_framed _, launchGlue_moves _, launchGlue_rl _⟩

theorem onStoredStateRead_stretch (s : One.State Unit) (b : Bool) (holes : Option (Array ChatList.Hole)) :
    Stretch s (s.onStoredStateRead b holes) :=
  ⟨onStoredStateRead_glued _ _ _, by unfold One.State.onStoredStateRead; split <;> rfl, onStoredStateRead_framed _ _ _,
    Moves.ofEq (onStoredStateRead_sync _ _ _), onStoredStateRead_rl _ _ _⟩

theorem startOthers_stretch {v : One.State Unit} (m : World) {st : One.Stepped Unit} (h : Stretch v st) :
    Stretch v (startOthers m st) := by
  unfold startOthers; split
  · exact h.then (fun t => onStoredStateRead_stretch t _ _)
  · exact h

theorem startOthers_LH (m : World) (st : One.Stepped Unit) (h : LH st.state) : LH (startOthers m st).state := by
  unfold startOthers; split
  · simp only [One.Stepped.then]; exact onStoredStateRead_LH _ _ _ h
  · exact h

/-- The view a main move's glue starts from: the world's glue, priority machine and clock, the moved M3 world's
channels. -/
abbrev mainView (w : SyncWorld) (m : World) : One.State Unit := ({ w with main := m } : SyncWorld).view

theorem mainGlue_stretch (w : SyncWorld) (c : Choice) (m : World) : Stretch (mainView w m) (w.mainGlue c m) := by
  unfold SyncWorld.mainGlue
  dsimp only
  have hl : Stretch (mainView w m) (if (c == .launch) = true then (mainView w m).launchGlue
      else (mainView w m).unchanged) := by
    split
    · exact launchGlue_stretch _
    · exact Stretch.unchanged _
  split
  · exact (hl.then (fun t => afterMachine_stretch t _ _)).then (fun t => afterMachine_stretch t _ _)
  · exact hl.then (fun t => afterMachine_stretch t _ _)

theorem mainGlue_LH (w : SyncWorld) (c : Choice) (m : World) (hk : (mainView w m).sync.priority.policy.kind = .mainApp)
    (h : LH (mainView w m)) : LH (w.mainGlue c m).state := by
  unfold SyncWorld.mainGlue
  dsimp only
  have hl : LH (if (c == .launch) = true then (mainView w m).launchGlue else (mainView w m).unchanged).state := by
    split
    · exact .inl (launchGlue_held _ hk)
    · exact h
  split
  · simp only [One.Stepped.then]
    exact afterMachine_LH _ _ _ (afterMachine_LH _ _ _ hl)
  · simp only [One.Stepped.then]
    exact afterMachine_LH _ _ _ hl

/-! ### A move's end: the priority machine's timers kept, the wake -/

/-- The state `SyncWorld.settle` keeps of a stretch's end. -/
def settleState (st : One.Stepped Unit) : One.State Unit :=
  (({ state := (st.state.absorb none (st.effects.filter One.Effect.isPriority)).state, effects := #[] } :
    One.Stepped Unit).withWake).state

theorem settleState_facts (st : One.Stepped Unit) :
    (settleState st).sync = st.state.sync ∧ (settleState st).clock = st.state.clock ∧
      (settleState st).config = st.state.config ∧ (settleState st).glue.pending = st.state.glue.pending ∧
      (settleState st).glue.launchHold = st.state.glue.launchHold ∧
      (settleState st).glue.refreshLaunched = st.state.glue.refreshLaunched ∧
      (settleState st).glue.timers = (st.state.absorb none (st.effects.filter One.Effect.isPriority)).state.glue.timers := by
  have hk := withWake_ck ({ state := (st.state.absorb none (st.effects.filter One.Effect.isPriority)).state, effects := #[] } :
    One.Stepped Unit)
  have ha := absorb_ck st.state none (st.effects.filter One.Effect.isPriority)
  simp only [One.State.ck, Prod.mk.injEq] at hk
  unfold settleState
  refine ⟨by rw [withWake_sync, absorb_sync], by rw [hk.2.2.1, ha.2.2], by rw [hk.1, ha.1],
    by rw [withWake_pending, absorb_pending], by rw [withWake_launchHold, absorb_launchHold],
    by rw [withWake_rl, absorb_rl], by rw [withWake_timers]⟩

theorem PT.filterPriority (E : Array (One.Effect Unit)) : PT (E.filter One.Effect.isPriority) := by
  intro e he m hm d t ms ht
  rw [Array.toList_filter, List.mem_filter] at he
  obtain ⟨_, hp⟩ := he
  subst hm
  cases m with
  | priority pe => revert ht; cases pe <;> simp_all [MachineEffect.timer?]
  | _ => simp [One.Effect.isPriority] at hp

/-- A stretch's end, settled: the cap's invariant kept, each cap the stretch started armed within the cap. -/
theorem settle_rinv (v : One.State Unit) (st : One.Stepped Unit) (hR : RInv v) (hcap : 0 < v.config.capMillis)
    (hkind : v.sync.priority.policy.kind = .mainApp) (hS : Stretch v st) (hLH : LH st.state) :
    RInv (settleState st) ∧ LH (settleState st) := by
  obtain ⟨hok, hcw, _, hco, hkd, _⟩ := hR
  have hG := hS.glued hco
  obtain ⟨xs, hxs⟩ := hS.moves.2
  have hpp := prioritySteps_props v.sync.priority xs hok
  have hclk : st.state.clock = v.clock := ck_clock hS.ck
  obtain ⟨fs, fc, fcfg, fp, fl, _, ft⟩ := settleState_facts st
  have hpr : (settleState st).sync.priority = prioritySteps v.sync.priority xs := by rw [fs, hxs]
  have hcf : (settleState st).config = v.config := fcfg.trans hG.2.2
  have hck : (settleState st).clock = v.clock := fc.trans hclk
  have htm : ∀ tm ∈ v.glue.timers, tm ∈ (settleState st).glue.timers := by
    intro tm h
    rw [ft]
    apply absorb_timers_sub
    rw [hS.framed.2]; exact h
  have hLH' : LH (settleState st) := LH.ofSame hLH (by rw [fs]) fl
  refine ⟨⟨by rw [hpr]; exact hpp.1, ?_, ?_, ?_, ?_, ?_⟩, hLH'⟩
  · intro u hu
    rw [fs] at hu
    rcases hG.1 u hu with h | ⟨m, hm, hmc⟩
    · rcases hcw u h with ⟨tm, htm', hc, hlt, hle⟩ | ⟨q, hq, hqi⟩
      · left
        exact ⟨tm, htm tm htm', hc, by rw [hck]; exact hlt, by rw [hck, hcf]; exact hle⟩
      · right
        exact ⟨q, by rw [fp, hS.framed.1]; exact hq, hqi⟩
    · have hm' : capEffect u m ∈ (st.effects.filter One.Effect.isPriority).toList := by
        rw [Array.toList_filter, List.mem_filter]; exact ⟨hm, rfl⟩
      obtain ⟨tm, htm', hc, hdue⟩ := absorb_cap st.state none _ u m hm'
      left
      refine ⟨tm, by rw [ft]; exact htm', hc, ?_, ?_⟩
      · rw [hck, hdue, hclk, hmc]; omega
      · rw [hck, hcf, hdue, hclk, hmc]; exact Nat.le_refl _
  · intro hl hnh
    rcases hLH' with h | h
    · rw [h] at hnh; cases hnh
    · rw [h] at hl; cases hl
  · unfold CapOk; rw [hpr, hpp.2.1, hcf]; exact hco
  · rw [hpr, hpp.2.1, hcf]; exact hkd
  · intro hx
    rw [hpr, hpp.2.1, hkind] at hx; cases hx

theorem settle_timPri (st : One.Stepped Unit) (h : TimPri st.state) : TimPri (settleState st) := by
  intro t ht
  rw [(settleState_facts st).2.2.2.2.2.2] at ht
  exact absorb_timPri _ _ _ h (PT.filterPriority _) t ht

/-! ### The world's invariant -/

theorem rinv_congr {a b : One.State Unit} (hp : b.sync.priority = a.sync.priority) (hg : b.glue = a.glue)
    (hc : b.clock = a.clock) (hcap : b.config.capMillis = a.config.capMillis) (hk : b.config.kind = a.config.kind)
    (h : RInv a) : RInv b := by
  unfold RInv CapW CapOk at *
  rw [hp, hg, hc, hcap, hk]
  exact h

/-- The hold's invariant of a one world: the cap's, the first launch's hold only beside the priority machine's, the
glue's inbox and timers the priority machine's, the refresh machine never launched. -/
structure SwHold (w : SyncWorld) : Prop where
  rinv : RInv w.view
  lh : LH w.view
  timers : TimPri w.view
  pend : PendPri w.view
  rl : w.glue.refreshLaunched = false

/-- The world's part of a state `t` of the one step. -/
theorem SwHold.ofState (w : SyncWorld) (t : One.State Unit) (hp : w.prio = t.sync.priority) (hg : w.glue = t.glue)
    (hc : w.clock = t.clock) (hcap : t.config.capMillis = 10000) (hk : t.config.kind = .mainApp)
    (hR : RInv t) (hL : LH t) (hT : TimPri t) (hP : PendPri t) (hr : t.glue.refreshLaunched = false) : SwHold w where
  rinv := rinv_congr hp hg hc (hcap.trans rfl).symm (hk.trans rfl).symm hR
  lh := LH.ofSame hL (by show w.prio.held = _; rw [hp]) (by show w.glue.launchHold = _; rw [hg])
  timers := by intro x hx; exact hT x (by rw [← hg]; exact hx)
  pend := by intro x hx; exact hP x (by rw [← hg]; exact hx)
  rl := by rw [hg]; exact hr

theorem SwHold.kind {w : SyncWorld} (h : SwHold w) : w.prio.policy.kind = .mainApp := h.rinv.2.2.2.2.1.mpr rfl

theorem SwHold.view (w : SyncWorld) (h : SwHold w) :
    RInv w.view ∧ LH w.view ∧ TimPri w.view ∧ PendPri w.view ∧ w.view.glue.refreshLaunched = false :=
  ⟨h.rinv, h.lh, h.timers, h.pend, h.rl⟩

/-- Nothing held, nothing armed: a world's start, and what a kill leaves. -/
theorem swHold_start (w : SyncWorld) (hg : w.glue = {}) (hp : w.prio = Priority.initial { kind := .mainApp, capMillis := 10000 }) :
    SwHold w := by
  refine ⟨⟨?_, ?_, ?_, ?_, ?_, ?_⟩, ?_, ?_, ?_, ?_⟩
  · show w.prio.timerOk; rw [hp]; rfl
  · intro u hu; change w.prio.timer = some u at hu; rw [hp] at hu; cases hu
  · intro hl; change w.glue.launchHold = true at hl; rw [hg] at hl; cases hl
  · show w.prio.policy.capMillis = 10000; rw [hp]; rfl
  · show w.prio.policy.kind = .mainApp ↔ _; rw [hp]; exact ⟨fun _ => rfl, fun _ => rfl⟩
  · intro hx; change w.prio.policy.kind = .notificationExtension at hx; rw [hp] at hx; cases hx
  · right; show w.glue.launchHold = false; rw [hg]
  · intro x hx; change x ∈ w.glue.timers at hx; rw [hg] at hx; cases hx
  · intro x hx; change x ∈ w.glue.pending at hx; rw [hg] at hx; cases hx
  · rw [hg]

theorem settle_view (v : SyncWorld) (st : One.Stepped Unit) :
    (v.settle st).prio = (settleState st).sync.priority ∧ (v.settle st).glue = (settleState st).glue ∧
      (v.settle st).clock = (settleState st).clock := ⟨rfl, rfl, rfl⟩

/-- A stretch from the view of `{ w with main := m }`, settled: the invariant of the settled world. -/
theorem settle_hold (w : SyncWorld) (m : World) (v : SyncWorld) (st : One.Stepped Unit) (h : SwHold w)
    (hS : Stretch (mainView w m) st) (hL : LH st.state) : SwHold (v.settle st) := by
  have hR : RInv (mainView w m) := rinv_congr rfl rfl rfl rfl rfl h.rinv
  have hsr := settle_rinv (mainView w m) st hR (by show (0 : Nat) < 10000; decide) h.kind hS hL
  obtain ⟨fs, fc, fcfg, fp, _, fr, _⟩ := settleState_facts st
  have hcfg : (settleState st).config = oneConfig m := fcfg.trans (ck_config hS.ck)
  refine SwHold.ofState _ (settleState st) rfl rfl rfl (by rw [hcfg]; rfl) (by rw [hcfg]; rfl) hsr.1 hsr.2
    (settle_timPri st ?_) ?_ ?_
  · intro x hx; rw [hS.framed.2] at hx; exact h.timers x hx
  · intro x hx; rw [fp, hS.framed.1] at hx; exact h.pend x hx
  · rw [fr, hS.rl]; exact h.rl

theorem hostStep_launchHold (s : One.State Unit) (c : One.Clock) (x : One.HostInput Unit) (hx : WorldHost x) :
    (s.step c (.host x)).state.glue.launchHold = s.glue.launchHold := by
  unfold One.State.step
  dsimp only
  rw [withWake_launchHold, absorb_launchHold]
  simp only [One.State.stepInput, One.Stepped.then]
  rw [fire_launchHold, onHost_glue_launchHold _ _ hx]
  rfl

/-- A host's step of the world's (`firstPage`, `chainEnd`, `tick`), adopted. -/
theorem adopt_host_hold (w v : SyncWorld) (c : One.Clock) (x : One.HostInput Unit) (hx : WorldHost x) (h : SwHold w)
    : SwHold (v.adopt (w.view.step c (.host x))) := by
  have hst := hostStep_pri w.view c x hx h.timers h.rl
  have hcfg := step_config w.view c (.host x)
  refine SwHold.ofState _ (w.view.step c (.host x)).state rfl rfl rfl (by rw [hcfg]; rfl) (by rw [hcfg]; rfl)
    (step_RInv _ c _ h.rinv (by show (0 : Nat) < 10000; decide)) ?_ hst.1 (PendPri.ofApp h.pend hst.2.1) hst.2.2.1
  exact LH.ofSame h.lh (by rw [hostStep_sync]) (hostStep_launchHold _ _ _ hx)

/-- The kept reads of a world whose kept effects are reset reads start no timer. -/
theorem kt_view {w : SyncWorld} (hk : w.KeptOk) : KT w.view := by
  intro e he
  obtain ⟨tk, c, rfl, _⟩ := hk e he
  rfl

theorem adopt_run_hold (w v : SyncWorld) (h : SwHold w) (hk : w.KeptOk) (hp : w.runsPriority = true) :
    SwHold (v.adopt (w.view.step w.clock .run)) := by
  have hpri : ∀ p, w.view.next = some p → ∃ y, p.input = .priority y := by
    intro p hn
    unfold SyncWorld.runsPriority at hp
    rw [hn] at hp
    cases hq : p.input with
    | priority y => exact ⟨y, rfl⟩
    | _ => simp [hq] at hp
  have hst := runStep_pri w.view w.clock h.timers h.rl (kt_view hk) h.pend hpri
  have hcfg := step_config w.view w.clock .run
  obtain ⟨sfs, _, _, sfl, _, _, _⟩ := step_facts w.view w.clock .run
  have hLH : LH (w.view.step w.clock .run).state := by
    have := (run_input (w.view.takeClock w.clock)).2.2.2.2.2.2 h.lh
    simp only [One.State.stepInput] at this sfs sfl
    exact LH.ofSame this (by rw [sfs]) sfl
  exact SwHold.ofState _ (w.view.step w.clock .run).state rfl rfl rfl (by rw [hcfg]; rfl) (by rw [hcfg]; rfl)
    (step_RInv _ _ _ h.rinv (by show (0 : Nat) < 10000; decide)) hLH hst.1 hst.2.1 hst.2.2.1

/-- The same glue, priority machine and clock. -/
theorem SwHold.same {w w' : SyncWorld} (h : SwHold w) (hg : w'.glue = w.glue) (hp : w'.prio = w.prio)
    (hc : w'.clock = w.clock) : SwHold w' :=
  SwHold.ofState w' w.view hp hg hc rfl rfl h.rinv h.lh h.timers h.pend h.rl

theorem sw_hold_step {w w' : SyncWorld} (h : SwHold w) (hk : w.KeptOk) (s : SStep w w') : SwHold w' := by
  obtain ⟨c, hn⟩ := s
  cases c with
  | main c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn
    · obtain ⟨m, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      by_cases hkl : c = .kill
      · subst hkl; rw [afterMain_kill]
        exact swHold_start _ rfl rfl
      · cases hext : c.isExt
        · rw [afterMain_glue w c m hkl hext]
          exact settle_hold w m _ _ h (startOthers_stretch m (mainGlue_stretch w c m))
            (startOthers_LH m _ (mainGlue_LH w c m h.kind (LH.ofSame h.lh rfl rfl)))
        · rw [afterMain_ext w c m hext]
          exact h.same rfl rfl rfl
  | firstPage cs hole =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact adopt_host_hold w w _ _ (.inl ⟨_, _, rfl⟩) h
    · cases hn
  | chainEnd i =>
    simp only [SyncWorld.next] at hn
    split at hn
    · obtain ⟨g, _, rfl⟩ := Option.map_eq_some_iff.mp hn
      exact adopt_host_hold w _ _ _ (.inr (.inl ⟨_, rfl⟩)) h
    · cases hn
  | tick c =>
    simp only [SyncWorld.next] at hn
    split at hn
    · cases hn; exact adopt_host_hold w w _ _ (.inr (.inr rfl)) h
    · cases hn
  | run =>
    simp only [SyncWorld.next] at hn
    split at hn
    · rename_i hc
      cases hn
      exact adopt_run_hold w w h hk (by simp only [Bool.and_eq_true] at hc; exact hc.2)
    · cases hn
  | answerPage ch =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact h.same rfl rfl rfl
  | observe i =>
    simp only [SyncWorld.next] at hn
    obtain ⟨m, _, rfl⟩ := Option.map_eq_some_iff.mp hn
    exact settle_hold w m _ _ h (afterMachine_stretch _ _ _) (afterMachine_LH _ _ _ (LH.ofSame h.lh rfl rfl))
  | cl _ | tl _ | rs _ | ob _ | rf _ | rx _ | ct _ =>
    have := sw_domain_frame rfl hn
    exact h.same this.2.1 this.2.2.1 this.2.2.2.1
  | hs _ => rw [sw_hist_eq hn]; exact h.same rfl rfl rfl

/-- The hold's invariant of every reachable one world. -/
theorem sw_hold_always {w : SyncWorld} (h : SReachable w) : SwHold w := by
  induction h with
  | initial | fresh => exact swHold_start _ rfl rfl
  | step hr s ih => exact sw_hold_step ih (keptOk_reaches hr) s

end Proofs
