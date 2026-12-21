import Proofs.One.SwHold
import Proofs.World.Liveness

/-!
M3's run in the one world (phase C4c, Task 7). A held one world releases by its own quiescent moves, the M3 world and
the domains unmoved (`sw_released`): the host's timer at a time past every deadline fires the cap, whose fire waits in
the inbox behind the priority machine's inputs only; each run takes one of them and keeps the cap, or releases; the
cap's own fire releases. Released, nothing is kept (`HeldOrClear`), so the one step keeps no M3 move. Every M3 quiescent
run is then followed by the one world, released before each move the hold keeps (`sw_lift`), and from every reachable one
world quiescent moves reach one whose M3 world is synced, the account and every channel, with nothing held or kept
(`sw_m3_synced_reachable`).
-/

namespace Proofs

open Model SyncCore SyncCore.One

/-! ### The one world's quiescent moves -/

def _root_.Model.SChoice.isUnwatch : SChoice → Bool
  | .main c => c.isUnwatch
  | _ => false

/-- A quiescent move of the one world: a quiescent choice while no view watches, else an unwatch (M3's rule). -/
inductive SQuiescentStep : SyncWorld → SyncWorld → Prop
  | next (c : SChoice) : c.quiescent = true → (w.main.chan.watches = [] ∨ c.isUnwatch = true) → w.next c = some w' →
      SQuiescentStep w w'

inductive SQuiescentRun : SyncWorld → SyncWorld → Prop
  | refl (w : SyncWorld) : SQuiescentRun w w
  | step : SQuiescentStep w w₁ → SQuiescentRun w₁ w₂ → SQuiescentRun w w₂

theorem SQuiescentRun.trans {a b c : SyncWorld} (r1 : SQuiescentRun a b) (r2 : SQuiescentRun b c) : SQuiescentRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem SQuiescentStep.step {w w' : SyncWorld} (s : SQuiescentStep w w') : SStep w w' := by
  obtain ⟨c, _, _, h⟩ := s; exact .next c h

theorem SQuiescentRun.reachable {w w' : SyncWorld} (h : SReachable w) (r : SQuiescentRun w w') : SReachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (.step h s.step)

/-- `w'` is `w` but for the glue, the priority machine, the clocks and the chain ends. -/
def GlueMoved (w w' : SyncWorld) : Prop :=
  w' = { w with glue := w'.glue, prio := w'.prio, clock := w'.clock, chainEnds := w'.chainEnds }

theorem GlueMoved.refl (w : SyncWorld) : GlueMoved w w := rfl

theorem GlueMoved.trans {a b c : SyncWorld} (h1 : GlueMoved a b) (h2 : GlueMoved b c) : GlueMoved a c := by
  unfold GlueMoved at *
  rw [h2, h1]

theorem GlueMoved.main {w w' : SyncWorld} (h : GlueMoved w w') : w'.main = w.main := by rw [h]

theorem adopt_glueMoved (w : SyncWorld) (st : One.Stepped Unit) : GlueMoved w (w.adopt st) := rfl

/-! ### The priority machine keeps its cap but by a release -/

/-- Only a `chainStarted` on an unheld machine starts a cap. -/
theorem startTimer_only (q : Priority.State) (y : Priority.Input) (u : Token) (m : Nat)
    (h : Priority.Effect.startTimer u m ∈ (q.step y).effects) : y = .chainStarted ∧ q.held = false := by
  rcases stepMain_none_or q y with ⟨e, _⟩ | e <;> rw [e] at h
  · cases y with
    | chainStarted =>
      refine ⟨rfl, ?_⟩
      simp only [Priority.State.stepMain, Priority.State.onChainStarted] at h
      cases hh : q.held <;> by_cases hp : q.phase = .catchingUp <;> simp_all
    | chainEnded =>
      rw [Priority.State.stepMain, Priority.settle_eq] at h; split at h <;> simp_all [Priority.release_snd, Priority.Stepped.none]
    | firstPage =>
      rw [Priority.State.stepMain, Priority.settle_eq] at h; split at h <;> simp_all [Priority.release_snd, Priority.Stepped.none]
    | pending =>
      rw [Priority.State.stepMain, Priority.settle_eq] at h; split at h <;> simp_all [Priority.release_snd, Priority.Stepped.none]
    | idle =>
      simp only [Priority.State.stepMain, Priority.State.onIdle] at h
      by_cases hp : q.phase = .idle <;> simp_all [Priority.release_snd]
    | timerFired t =>
      simp only [Priority.State.stepMain, Priority.State.onTimerFired] at h
      split at h <;> simp_all [Priority.release_snd, Priority.Stepped.none]
  · simp [Priority.Stepped.none] at h

/-- A held priority machine's step keeps its cap, or ends it; so does any step but a `chainStarted`. -/
theorem step_timer_keep (q : Priority.State) (y : Priority.Input) (h : y ≠ .chainStarted ∨ q.held = true) (t : Token)
    (ht : (q.step y).state.timer = some t) : q.timer = some t := by
  rcases Priority.step_timer q y t ht with h' | ⟨m, hm⟩
  · exact h'
  · obtain ⟨hy, hh⟩ := startTimer_only q y t m hm
    rcases h with h | h
    · exact absurd hy h
    · rw [hh] at h; cases h

theorem refreshPending_timer {H : Type} (s : One.State H) (f : Bool) (t : Token)
    (h : (s.refreshPending f).state.sync.priority.timer = some t) : s.sync.priority.timer = some t := by
  unfold One.State.refreshPending at h
  split at h
  · exact h
  · dsimp only at h
    split at h
    · rw [stepPriority_sync] at h
      exact step_timer_keep _ _ (.inl (by simp)) t h
    · exact h

/-- A run of the inbox's priority head, on a held machine: the cap after it, if any, is the cap before. -/
theorem run_timer_keep {H : Type} (s : One.State H) (p : Posted H) (y : Priority.Input) (hn : s.next = some p)
    (hp : p.input = .priority y) (hh : s.sync.priority.held = true) (t : Token)
    (ht : s.run.state.sync.priority.timer = some t) : s.sync.priority.timer = some t := by
  have hF : s.dropNext.fire.state.sync = s.sync := by rw [fire_sync, dropNext_sync]
  by_cases hy : (∃ cs hole q, y = .firstPage cs hole q) ∨ (∃ q, y = .pending q)
  · unfold One.State.run at ht
    rw [hn] at ht
    dsimp only at ht
    have hr : ∃ y', s.dropNext.fire.state.asRun p.input =
        ((s.dropNext.fire.state.pageReport).1, .priority y') ∧
        ((∃ a b c, y' = .firstPage a b c) ∨ (∃ q, y' = .pending q)) := by
      rw [hp]
      rcases hy with ⟨cs, hole, q, rfl⟩ | ⟨q, rfl⟩
      · refine ⟨_, rfl, ?_⟩; unfold One.State.pageReport; dsimp only; split
        · exact .inl ⟨_, _, _, rfl⟩
        · exact .inr ⟨_, rfl⟩
      · refine ⟨_, rfl, ?_⟩; unfold One.State.pageReport; dsimp only; split
        · exact .inl ⟨_, _, _, rfl⟩
        · exact .inr ⟨_, rfl⟩
    obtain ⟨y', hr, hy'⟩ := hr
    rw [hr] at ht
    rw [(stepNow_priority_state _ y').1] at ht
    have hps : s.dropNext.fire.state.pageReport.1.sync = s.sync := by
      unfold One.State.pageReport; dsimp only; rw [withPage_sync, hF]
    rcases hy' with ⟨a, b, c, rfl⟩ | ⟨q, rfl⟩
    · simp only [One.State.beforeRun, One.State.unchanged] at ht
      rw [hps] at ht
      exact step_timer_keep _ _ (.inl (by simp)) t ht
    · simp only [One.State.beforeRun, One.State.unchanged] at ht
      rw [hps] at ht
      exact step_timer_keep _ _ (.inl (by simp)) t ht
  · have hy1 : ∀ cs hole q, y ≠ .firstPage cs hole q := fun cs hole q h => hy (.inl ⟨cs, hole, q, h⟩)
    have hy2 : ∀ q, y ≠ .pending q := fun q h => hy (.inr ⟨q, h⟩)
    rw [run_priority_state s p y hn hp hy1 hy2] at ht
    cases y with
    | chainEnded =>
      simp only [One.State.beforeRun] at ht
      have := step_timer_keep _ _ (.inl (by simp)) t ht
      have := refreshPending_timer _ _ t this
      rw [hF] at this; exact this
    | chainStarted =>
      simp only [One.State.beforeRun, One.State.unchanged] at ht
      rw [hF] at ht
      exact step_timer_keep _ _ (.inr hh) t ht
    | idle =>
      simp only [One.State.beforeRun, One.State.unchanged] at ht
      rw [hF] at ht
      exact step_timer_keep _ _ (.inl (by simp)) t ht
    | timerFired u =>
      simp only [One.State.beforeRun, One.State.unchanged] at ht
      rw [hF] at ht
      exact step_timer_keep _ _ (.inl (by simp)) t ht
    | firstPage cs hole q => exact absurd rfl (hy1 cs hole q)
    | pending q => exact absurd rfl (hy2 q)

/-! ### The host's timer past every deadline fires them all -/

theorem fireAll_removes {H : Type} (L : List Timer) (acc : One.Stepped H) :
    ∀ tm ∈ (L.foldl (fun acc t => acc.then (·.fireOne t)) acc).state.glue.timers, tm ∈ acc.state.glue.timers ∧ tm ∉ L := by
  induction L generalizing acc with
  | nil => intro tm h; exact ⟨h, by simp⟩
  | cons t L ih =>
    intro tm h
    simp only [List.foldl] at h
    obtain ⟨h1, h2⟩ := ih _ tm h
    simp only [One.Stepped.then, One.State.fireOne] at h1
    rw [post_timers] at h1
    simp only [One.State.dropTimer, List.mem_filter, bne_iff_ne, ne_eq] at h1
    refine ⟨h1.1, ?_⟩
    simp only [List.mem_cons, not_or]
    exact ⟨h1.2, h2⟩

theorem fire_all_due {H : Type} (s : One.State H) (h : ∀ tm ∈ s.glue.timers, tm.due ≤ s.now tm.kind) :
    s.fire.state.glue.timers = [] := by
  unfold One.State.fire
  simp only [One.Stepped.then]
  rw [fireResume_timers]
  unfold One.State.fireAll
  apply List.eq_nil_iff_forall_not_mem.mpr
  intro tm htm
  obtain ⟨h1, h2⟩ := fireAll_removes s.dueTimers s.unchanged tm htm
  apply h2
  unfold One.State.dueTimers
  rw [List.mem_mergeSort, List.mem_filter]
  exact ⟨h1, by simpa using h tm h1⟩

theorem absorb_glue_timers {H : Type} (s : One.State H) (ran : Option (Sync.Input H)) (E : Array (One.Effect H))
    (h : GlueOnly E) : (s.absorb ran E).state.glue.timers = s.glue.timers := by
  unfold One.State.absorb
  rw [← Array.foldl_toList]
  refine SyncCore.One.foldl_inv (fun acc : One.Stepped H => acc.state.glue.timers = s.glue.timers) _ _ ?_ _ rfl
  intro acc e he hacc
  split
  · exfalso
    have := h _ he
    simp [One.Effect.domain?] at this
  · exact hacc

theorem le_sum_of_mem {l : List Nat} {x : Nat} (h : x ∈ l) : x ≤ l.sum := by
  induction l with
  | nil => cases h
  | cons a l ih =>
    simp only [List.sum_cons]
    rcases List.mem_cons.mp h with h | h
    · subst h; omega
    · have := ih h; omega

/-- A time past every deadline of the world's timers. -/
def _root_.Model.SyncWorld.pastAll (w : SyncWorld) : One.Clock :=
  let t := w.clock.up + w.clock.connected + (w.glue.timers.map (·.due)).sum
  { wall := w.clock.wall, up := t, connected := t }

theorem tick_fires (w : SyncWorld) : (w.view.step w.pastAll (.host .wake)).state.glue.timers = [] := by
  have hall : ∀ tm ∈ (w.view.takeClock w.pastAll).glue.timers, tm.due ≤ (w.view.takeClock w.pastAll).now tm.kind := by
    intro tm htm
    have hle : tm.due ≤ (w.glue.timers.map (·.due)).sum := le_sum_of_mem (List.mem_map.mpr ⟨tm, htm, rfl⟩)
    simp only [One.State.takeClock, SyncWorld.pastAll, SyncWorld.view]
    cases tm.kind <;> simp only [One.State.now] <;> omega
  unfold One.State.step
  dsimp only
  rw [withWake_timers]
  simp only [One.State.stepInput, One.Stepped.then]
  rw [absorb_glue_timers _ _ _ (GlueOnly.append (onHost_glue _ _) (fire_glue _))]
  exact fire_all_due _ hall

/-! ### A held world releases by its own moves -/

theorem SwHold.unheld {w : SyncWorld} (h : SwHold w) (hp : w.prio.held = false) : w.view.held = false := by
  rcases h.lh with h' | h'
  · change w.prio.held = true at h'; rw [hp] at h'; cases h'
  · show (w.prio.held || w.glue.launchHold) = false
    rw [hp]; exact h'

theorem SwHold.held {w : SyncWorld} (h : SwHold w) (hv : w.view.held = true) : w.prio.held = true := by
  cases hp : w.prio.held
  · rw [h.unheld hp] at hv; cases hv
  · rfl

theorem SwHold.timer {w : SyncWorld} (h : SwHold w) (hp : w.prio.held = true) : ∃ u, w.prio.timer = some u := by
  have hok : w.prio.held = w.prio.timer.isSome := h.rinv.1
  rw [hp] at hok
  exact Option.isSome_iff_exists.mp hok.symm

theorem view_next_cons (w : SyncWorld) (p : One.Posted Unit) (rest : List (One.Posted Unit))
    (hp : w.glue.pending = p :: rest) : w.view.next = some p := by
  have hg : w.view.glue.pending = p :: rest := hp
  unfold One.State.next
  rw [hg]

/-- From a held world whose cap `u` waits in the inbox behind `n` inputs, the runs release it. -/
theorem sw_runs_release (u : Token) : ∀ n (w : SyncWorld), SReachable w → w.main.core.isSome = true →
    w.main.chan.watches = [] → w.prio.held = true → w.prio.timer = some u →
    ∀ pre q post, w.glue.pending = pre ++ q :: post → q.input = capFire u → pre.length = n →
    ∃ w', SQuiescentRun w w' ∧ GlueMoved w w' ∧ w'.view.held = false := by
  intro n
  induction n with
  | zero =>
    intro w h hc hw hh ht pre q post hp hq hn
    have pre0 : pre = [] := List.eq_nil_of_length_eq_zero hn
    subst pre0
    have H := sw_hold_always h
    have hnx := view_next_cons w q post hp
    have hrp : w.runsPriority = true := by
      unfold SyncWorld.runsPriority; rw [hnx]; simp only; rw [hq]; rfl
    have hnext : w.next .run = some (w.adopt (w.view.step w.clock .run)) := by
      simp [SyncWorld.next, hc, hrp]
    have st : SQuiescentStep w (w.adopt (w.view.step w.clock .run)) := .next .run rfl (.inl hw) hnext
    have h2 := sw_hold_always (SQuiescentRun.reachable h (.step st (.refl _)))
    refine ⟨_, .step st (.refl _), adopt_glueMoved _ _, h2.unheld ?_⟩
    have hsync := (step_facts w.view w.clock .run).1
    have htn : (w.view.takeClock w.clock).run.state.sync.priority.timer = none :=
      run_capFire (w.view.takeClock w.clock) q u (by rw [next_takeClock]; exact hnx) hq ht H.rinv.1 H.kind
    have hok : (w.adopt (w.view.step w.clock .run)).prio.held = (w.adopt (w.view.step w.clock .run)).prio.timer.isSome :=
      h2.rinv.1
    rw [hok]
    show ((w.view.step w.clock .run).state.sync.priority.timer).isSome = false
    simp only [One.State.stepInput] at hsync
    rw [hsync, htn]; rfl
  | succ k ih =>
    intro w h hc hw hh ht pre q post hp hq hn
    obtain ⟨p, pre', rfl⟩ : ∃ p pre', pre = p :: pre' := by
      cases pre with
      | nil => cases hn
      | cons p pre' => exact ⟨p, pre', rfl⟩
    have H := sw_hold_always h
    have hp' : w.glue.pending = p :: (pre' ++ q :: post) := by rw [hp]; rfl
    have hnx := view_next_cons w p _ hp'
    obtain ⟨y, hy⟩ := H.pend p (by show p ∈ w.glue.pending; rw [hp']; exact List.mem_cons_self)
    have hrp : w.runsPriority = true := by
      unfold SyncWorld.runsPriority; rw [hnx]; simp only; rw [hy]
    have hnext : w.next .run = some (w.adopt (w.view.step w.clock .run)) := by
      simp [SyncWorld.next, hc, hrp]
    have st : SQuiescentStep w (w.adopt (w.view.step w.clock .run)) := .next .run rfl (.inl hw) hnext
    have hr2 := SQuiescentRun.reachable h (.step st (.refl _))
    have h2 := sw_hold_always hr2
    cases hv : (w.adopt (w.view.step w.clock .run)).view.held
    · exact ⟨_, .step st (.refl _), adopt_glueMoved _ _, hv⟩
    · have hh2 := h2.held hv
      obtain ⟨t, ht2⟩ := h2.timer hh2
      have hsync := (step_facts w.view w.clock .run).1
      simp only [One.State.stepInput] at hsync
      have ht2' : (w.view.takeClock w.clock).run.state.sync.priority.timer = some t := by
        rw [← hsync]; exact ht2
      have htu := run_timer_keep (w.view.takeClock w.clock) p y (by rw [next_takeClock]; exact hnx) hy hh t ht2'
      change w.prio.timer = some t at htu
      rw [ht] at htu
      cases htu
      obtain ⟨e, he, _⟩ := runStep_tail w.view w.clock H.timers H.rl p _ hp'
      obtain ⟨w', r', hg', hv'⟩ := ih (w.adopt (w.view.step w.clock .run)) hr2 hc hw hh2 ht2 pre' q (post ++ e)
        (by show (w.view.step w.clock .run).state.glue.pending = _; rw [he]; simp) hq
        (by simp at hn; exact hn)
      exact ⟨w', .step st r', (adopt_glueMoved _ _).trans hg', hv'⟩

/-- A one world whose core runs and no view watches releases its hold by glue moves alone: a tick past every timer
puts the cap's fire in the inbox, and the runs reach it. -/
theorem sw_released {w : SyncWorld} (h : SReachable w) (hc : w.main.core.isSome = true)
    (hw : w.main.chan.watches = []) : ∃ w', SQuiescentRun w w' ∧ GlueMoved w w' ∧ w'.view.held = false := by
  have hnext : w.next (.tick w.pastAll) = some (w.adopt (w.view.step w.pastAll (.host .wake))) := by
    simp [SyncWorld.next, hc]
  have st : SQuiescentStep w (w.adopt (w.view.step w.pastAll (.host .wake))) := .next _ rfl (.inl hw) hnext
  have r1 : SQuiescentRun w _ := .step st (.refl _)
  have hr1 := SQuiescentRun.reachable h r1
  have H1 := sw_hold_always hr1
  have g1 := adopt_glueMoved w (w.view.step w.pastAll (.host .wake))
  cases hv : (w.adopt (w.view.step w.pastAll (.host .wake))).view.held
  · exact ⟨_, r1, g1, hv⟩
  · have hh := H1.held hv
    obtain ⟨u, hu⟩ := H1.timer hh
    have hcap := H1.rinv.2.1 u hu
    have hq : ∃ q ∈ (w.adopt (w.view.step w.pastAll (.host .wake))).glue.pending, q.input = capFire u := by
      rcases hcap with ⟨tm, htm, _⟩ | hq
      · have hnil : (w.adopt (w.view.step w.pastAll (.host .wake))).view.glue.timers = [] := tick_fires w
        rw [hnil] at htm; cases htm
      · exact hq
    obtain ⟨q, hqm, hqi⟩ := hq
    obtain ⟨pre, post, hp⟩ := List.append_of_mem hqm
    have hm := g1.main
    obtain ⟨w', r', g', hv'⟩ := sw_runs_release u pre.length _ hr1 (by rw [hm]; exact hc) (by rw [hm]; exact hw)
      hh hu pre q post hp hqi rfl
    exact ⟨w', r1.trans r', g1.trans g', hv'⟩

/-! ### M3's quiescent runs lift to the one world -/

/-- The one step keeps an M3 quiescent move only while it holds, and then the move is a channel effect's run: the
core runs (the channel machine has effects) and no view watches. -/
theorem holds_quiescent {w : SyncWorld} (h : SReachable w) {c : Choice} (hq : c.quiescent = true)
    (hwatch : w.main.chan.watches = [] ∨ c.isUnwatch = true) (hh : w.holds c = true) :
    w.main.core.isSome = true ∧ w.main.chan.watches = [] := by
  cases c with
  | chPerform i =>
    have hne : w.main.chan.effects ≠ [] := by
      intro he
      simp [SyncWorld.holds, he] at hh
    have hw : w.main.chan.watches = [] := by
      rcases hwatch with hw | hw
      · exact hw
      · cases hw
    refine ⟨?_, hw⟩
    have L := (sw_inv h).cl
    have hcore : w.main.chan.core.isSome = true := by
      cases hc : w.main.chan.core with
      | none => exact absurd (L.idle hc).1 hne
      | some _ => rfl
    rw [L.cores] at hcore
    simp only [Bool.and_eq_true] at hcore
    exact hcore.1
  | recordPage _ | observe _ => cases hq
  | _ => simp [SyncWorld.holds] at hh

/-- Released, the one step keeps no M3 move. -/
theorem holds_released {w : SyncWorld} (h : SReachable w) (hv : w.view.held = false) (c : Choice)
    (hq : c.quiescent = true) : w.holds c = false := by
  have hclr : w.glue.kept.channelEffects = [] := by
    rcases clear_reaches h with h' | h'
    · rw [hv] at h'; cases h'
    · exact h'.2.2.2.2
  cases c with
  | chPerform i =>
    simp only [SyncWorld.holds]
    split
    · rw [hclr]; rfl
    · rfl
  | recordPage _ | observe _ => cases hq
  | _ => rfl

/-- An M3 quiescent run is followed by a one world over it, released before each move the one step keeps. -/
theorem sw_lift {m m' : World} {n : Nat} (r : QuiescentRun m n m') :
    ∀ W : SyncWorld, SReachable W → W.main = m → ∃ W', SQuiescentRun W W' ∧ W'.main = m' := by
  induction r with
  | refl => exact fun W _ hm => ⟨W, .refl W, hm⟩
  | @step a a1 _ _ s _ ih =>
    intro W hW hm
    obtain ⟨c, hq, hwatch, hn⟩ := s
    have hwatch0 : W.main.chan.watches = [] ∨ c.isUnwatch = true := by rw [hm]; exact hwatch
    obtain ⟨W1, r1, hm1⟩ : ∃ W1, SQuiescentRun W W1 ∧ W1.main = W.main ∧ W1.holds c = false := by
      cases hh : W.holds c
      · exact ⟨W, .refl W, rfl, hh⟩
      · obtain ⟨hc, hw⟩ := holds_quiescent hW hq hwatch0 hh
        obtain ⟨W1, r1, g1, hv1⟩ := sw_released hW hc hw
        exact ⟨W1, r1, g1.main, holds_released (r1.reachable hW) hv1 c hq⟩
    obtain ⟨hm1, hh1⟩ := hm1
    have hW1 := r1.reachable hW
    have hnext : W1.next (.main c) = some (W1.afterMain c a1) := by
      simp only [SyncWorld.next, hh1, Bool.false_eq_true, ↓reduceIte]
      rw [hm1, hm, hn]; rfl
    have hwatch1 : W1.main.chan.watches = [] ∨ c.isUnwatch = true := by rw [hm1]; exact hwatch0
    have r2 : SQuiescentRun W1 (W1.afterMain c a1) := .step (.next (.main c) hq hwatch1 hnext) (.refl _)
    obtain ⟨W', r3, hm'⟩ := ih _ (r2.reachable hW1) (afterMain_main _ _ _)
    exact ⟨W', r1.trans (r2.trans r3), hm'⟩

/-- M3's `synced_reachable` in the one world: from every reachable one world, quiescent moves reach one whose M3 world
is synced, the account and every channel, with nothing held and nothing kept. -/
theorem sw_m3_synced_reachable {w : SyncWorld} (h : SReachable w) :
    ∃ w', SQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.view.held = false ∧ w'.glue.kept.Clear ∧ Terminal w'.main := by
  have hm := sw_main_reachable h
  obtain ⟨n, m', r, ht⟩ := run_to_terminal hm w.main.bound w.main 0 (.refl _) (Nat.sub_le _ _)
  have hm' := r.reachable hm
  obtain ⟨W1, r1, hm1⟩ := sw_lift r w h rfl
  have hW1 := r1.reachable h
  obtain ⟨c, hcore, _⟩ := terminal_idle hm' ht
  obtain ⟨W2, r2, g2, hv2⟩ := sw_released hW1 (by rw [hm1, hcore]; rfl) (by rw [hm1]; exact terminal_watches ht)
  have hW2 := r2.reachable hW1
  have hm2 : W2.main = m' := by rw [g2.main, hm1]
  refine ⟨W2, r1.trans r2, ?_, ?_, hv2, ?_, by rw [hm2]; exact ht⟩
  · rw [hm2]; exact terminal_synced hm' ht
  · rw [hm2]; exact fun c hc => channel_terminal_synced hm' ht hc
  · rcases clear_reaches hW2 with h' | h'
    · rw [hv2] at h'; cases h'
    · exact h'

end Proofs
