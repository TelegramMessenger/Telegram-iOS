import Proofs.Priority.Safety
import Proofs.World.Liveness
import Proofs.History.Liveness
import Proofs.ReadState.Liveness
import Proofs.Outbox.Liveness

/-!
The priority world's liveness (M7 Task 4; nothing trails, no hypothesis beyond reachability):

- `priority_released_reachable`: from every reachable world one quiescent move at most (the cap's timer) releases the
  hold, leaving the M3 world as it was: the cap needs no network assumption (decision 7).
- `pw_synced_reachable` (M3's `synced_reachable` across the hold): from every reachable world quiescent moves reach one
  where the account and every channel are synced and nothing is held. The M3 world's run is followed move by move; a
  move the hold keeps waits for the cap's timer, and every chain that starts on the way may hold again only until its
  own timer.
- `held_not_starved` for each held domain (`hh_synced_reachable`, `rh_synced_reachable`, `oh_synced_reachable`): from
  every reachable held world, the release and then the domain world's own run (`history_synced_reachable`,
  `rs_synced_reachable`, `ob_synced_reachable`) reach its synced world, released: every held want is given and sent.
-/

namespace Model

open SyncCore SyncCore.Priority

/-! ### The cap -/

theorem PQuiescentRun.trans {a b c : PWorld} (r1 : PQuiescentRun a b) (r2 : PQuiescentRun b c) : PQuiescentRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem PQuiescentStep.step {w w' : PWorld} (s : PQuiescentStep w w') : PStep w w' := by
  cases s with
  | main c _ _ h => exact .next _ h
  | fireCap i h => exact .next _ h

theorem PQuiescentRun.reachable {w w' : PWorld} (h : PReachable w) (r : PQuiescentRun w w') : PReachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (.step h s.step)

/-- From every reachable world one quiescent move at most releases the hold (the cap's timer), the M3 world unmoved. -/
theorem priority_released_reachable {w : PWorld} (h : PReachable w) :
    ∃ w', PQuiescentRun w w' ∧ w'.main = w.main ∧ w'.prio.held = false := by
  have hi := pInv_always h
  cases hh : w.prio.held
  · exact ⟨w, .refl w, rfl, hh⟩
  · have hok := hi.timerOk
    unfold State.timerOk at hok
    rw [hh] at hok
    obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp hok.symm
    obtain ⟨i, hi', hti⟩ := List.getElem_of_mem (hi.timer t ht)
    have hnext : w.next (.fireCap i) = some ({ w with timers := w.timers.eraseIdx i }.feed (.timerFired t)) := by
      simp [PWorld.next, List.getElem?_eq_getElem hi', hti]
    refine ⟨_, .step (.fireCap i hnext) (.refl _), rfl, ?_⟩
    simp only [PWorld.feed]
    exact timerFired_releases w.prio t hi.kind ht hh

theorem PWorld.holds_released (w : PWorld) (c : Choice) (hh : w.prio.held = false) : w.holds c = false := by
  unfold PWorld.holds
  split
  · split
    · simp [holdsChannelEffect, hh]
    · rfl
  · rfl

/-! ### M3's run across the hold -/

/-- An M3 quiescent run is followed by a priority world over it, the cap's timer firing before each move the hold
keeps. -/
theorem pw_lift {m m' : World} {n : Nat} (r : QuiescentRun m n m') :
    ∀ W : PWorld, PReachable W → W.main = m → ∃ W', PQuiescentRun W W' ∧ W'.main = m' := by
  induction r with
  | refl => exact fun W _ hm => ⟨W, .refl W, hm⟩
  | @step a a1 _ _ s _ ih =>
    intro W hW hm
    obtain ⟨c, hq, hwatch, hn⟩ := s
    obtain ⟨W1, r1, hm1, hh1⟩ := priority_released_reachable hW
    have hW1 := r1.reachable hW
    have hnext : W1.next (.main c) = some (W1.afterMain c a1) := by
      simp only [PWorld.next, PWorld.holds_released W1 c hh1, Bool.false_eq_true, ↓reduceIte]
      rw [hm1, hm, hn]; rfl
    have hwatch1 : W1.main.chan.watches = [] ∨ c.isUnwatch = true := by rw [hm1, hm]; exact hwatch
    have r2 : PQuiescentRun W1 (W1.afterMain c a1) := .step (.main c hq hwatch1 hnext) (.refl _)
    obtain ⟨W', r3, hm'⟩ := ih _ (r2.reachable hW1) (PWorld.afterMain_main _ _ _)
    exact ⟨W', r1.trans (r2.trans r3), hm'⟩

/-- M3's `synced_reachable` across the hold: from every reachable world quiescent moves reach one where the account and
every channel are synced and nothing is held. -/
theorem pw_synced_reachable {w : PWorld} (h : PReachable w) :
    ∃ w', PQuiescentRun w w' ∧ Synced w'.main ∧ (∀ c ∈ w'.main.server.channels, ChannelSynced w'.main c.id) ∧
      w'.prio.held = false := by
  obtain ⟨n, m', _, r, hs, hch⟩ := Proofs.synced_reachable (pw_main_reachable h)
  obtain ⟨W1, r1, hm1⟩ := pw_lift r w h rfl
  obtain ⟨W2, r2, hm2, hh2⟩ := priority_released_reachable (r1.reachable h)
  refine ⟨W2, r1.trans r2, ?_, ?_, hh2⟩
  · rw [hm2, hm1]; exact hs
  · rw [hm2, hm1]; exact hch

/-! ### No held want starves -/

theorem HHQRun.trans {a b c : HHeldWorld} (r1 : HHQRun a b) (r2 : HHQRun b c) : HHQRun a c := by
  induction r1 with
  | refl => exact r2
  | step hq hn _ ih => exact .step hq hn (ih r2)

theorem hh_lift {a b : HistoryWorld} (r : HQRun a b) :
    ∀ W : HHeldWorld, W.h = a → W.held = false → ∃ W', HHQRun W W' ∧ W'.h = b ∧ W'.held = false := by
  induction r with
  | refl => exact fun W hm hh => ⟨W, .refl W, hm, hh⟩
  | @step a a1 _ c hq hn _ ih =>
    intro W hm hh
    have hnext : W.next (.inner c) = some { W with h := a1 } := by
      simp only [HHeldWorld.next, hh, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
      rw [hm, hn]; rfl
    obtain ⟨W', r', hm', hh'⟩ := ih { W with h := a1 } rfl hh
    exact ⟨W', .step (c := .inner c) hq hnext r', hm', hh'⟩

/-- `held_not_starved` for history: the release, then history's own run, reach a world where every viewed space of a
chat has no hole, released. -/
theorem hh_synced_reachable {w : HHeldWorld} (h : HHReachable w) (hc : w.h.core.isSome = true) :
    ∃ w', HHQRun w w' ∧ HistorySynced.b w'.h = true ∧ w'.held = false := by
  obtain ⟨b, r, hs⟩ := history_synced_reachable (hh_reachable h) hc
  have hrel : w.next .release = some { w with held := false } := rfl
  obtain ⟨W', r', hm', hh'⟩ := hh_lift r { w with held := false } rfl rfl
  exact ⟨W', .step (c := .release) rfl hrel r', hm' ▸ hs, hh'⟩

theorem RHQRun.trans {a b c : RHeldWorld} (r1 : RHQRun a b) (r2 : RHQRun b c) : RHQRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem rh_lift {a b : RWorld} (r : RQuiescentRun a b) :
    ∀ X : RHeldWorld, X.w = a → X.held = false → ∃ X', RHQRun X X' ∧ X'.w = b ∧ X'.held = false := by
  induction r with
  | refl => exact fun X hm hh => ⟨X, .refl X, hm, hh⟩
  | @step a a1 _ s _ ih =>
    intro X hm hh
    obtain ⟨X', r', hm', hh'⟩ := ih { X with w := a1 } rfl hh
    refine ⟨X', .step ?_ r', hm', hh'⟩
    cases s with
    | main c hq hwatch hn =>
      refine .main c hq (by rw [hm]; exact hwatch) ?_
      simp only [RHeldWorld.next, hh, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
      rw [hm, hn]; rfl
    | rs c hq hn =>
      refine .rs c hq ?_
      simp only [RHeldWorld.next, hh, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
      rw [hm, hn]; rfl

/-- `held_not_starved` for read state: the release, then the read state's own run, reach a world where every slot's
server mark is at or past its local mark with no operation stored, released. -/
theorem rh_synced_reachable {x : RHeldWorld} (h : RHReachable x) :
    ∃ x', RHQRun x x' ∧ Synced x'.w.main ∧ (∀ c ∈ x'.w.main.server.channels, ChannelSynced x'.w.main c.id) ∧
      ReadStateSynced x'.w.rs ∧ RsQuiet x'.w.rs ∧ x'.held = false := by
  obtain ⟨b, r, hs, hch, hrs, hq⟩ := rs_synced_reachable (rh_reachable h)
  have hrel : x.next .release = some { x with held := false } := rfl
  obtain ⟨X', r', hm', hh'⟩ := rh_lift r { x with held := false } rfl rfl
  exact ⟨X', .step (.release hrel) r', hm' ▸ hs, hm' ▸ hch, hm' ▸ hrs, hm' ▸ hq, hh'⟩

theorem OHQRun.trans {a b c : OHeldWorld} (r1 : OHQRun a b) (r2 : OHQRun b c) : OHQRun a c := by
  induction r1 with
  | refl => exact r2
  | step s _ ih => exact .step s (ih r2)

theorem oh_lift {a b : OWorld} (r : OQuiescentRun a b) :
    ∀ X : OHeldWorld, X.w = a → X.held = false → ∃ X', OHQRun X X' ∧ X'.w = b ∧ X'.held = false := by
  induction r with
  | refl => exact fun X hm hh => ⟨X, .refl X, hm, hh⟩
  | @step a a1 _ s _ ih =>
    intro X hm hh
    obtain ⟨X', r', hm', hh'⟩ := ih { X with w := a1 } rfl hh
    refine ⟨X', .step ?_ r', hm', hh'⟩
    cases s with
    | main c hq hwatch hn =>
      refine .main c hq (by rw [hm]; exact hwatch) ?_
      simp only [OHeldWorld.next, hh, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
      rw [hm, hn]; rfl
    | ob c hq hn =>
      refine .ob c hq ?_
      simp only [OHeldWorld.next, hh, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
      rw [hm, hn]; rfl

/-- `held_not_starved` for the outbox: the release, then the outbox's own run, reach *Synced*'s outbox clause,
released: every held background entry is sent too (the logs end empty). -/
theorem oh_synced_reachable {x : OHeldWorld} (h : OHReachable x) :
    ∃ x', OHQRun x x' ∧ Synced x'.w.main ∧ (∀ c ∈ x'.w.main.server.channels, ChannelSynced x'.w.main c.id) ∧
      OutboxSynced x'.w.ob ∧ ObQuiet x'.w.ob ∧ x'.held = false := by
  obtain ⟨b, r, hs, hch, hob, hq⟩ := ob_synced_reachable (oh_reachable h)
  have hrel : x.next .release = some { x with held := false } := rfl
  obtain ⟨X', r', hm', hh'⟩ := oh_lift r { x with held := false } rfl rfl
  exact ⟨X', .step (.release hrel) r', hm' ▸ hs, hm' ▸ hch, hm' ▸ hob, hm' ▸ hq, hh'⟩

end Model
