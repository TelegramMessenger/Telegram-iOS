import Proofs.World.LivenessMeasure
import Proofs.World.ChannelLiveness
import Proofs.World.AccountLatent
import Proofs.World.ChannelDelta
import Model.Bound

/-! The bounded liveness theorems (design section 7, M3 Task 4 with channels). The measure is
`Φ = (delta + 1) · acct + chMeasure`: `acct` is the account's measure with the channel-reset context's latent unit
(`AccountLatent`), lowered by every account quiescent step and raised by no channel step; `chMeasure` is the channel
measure (`Model/ChannelCost.lean`), lowered by every channel quiescent step and raised by at most `delta` by an account
step (`ChannelDelta`); `delta` reads the server's channels' pts, which no quiescent step moves. `Φ` is at most
`World.bound` (`quiescent_bounded`); a world with no quiescent step left is synced, every member channel too
(`terminal_synced`, `channel_terminal_synced`); `synced_reachable` follows. -/

namespace Proofs

open Model SyncCore

/-! ### No quiescent step moves the server's channels' pts -/

theorem chFeedIte_fold_server {α : Type} (l : List α) (p : α → Bool) (f : α → Channels.Input Unit) (w : World) :
    (l.foldl (fun w d => if p d then w.chFeed (f d) else w) w).server = w.server := by
  induction l generalizing w with
  | nil => rfl
  | cons d rest ih => simp only [List.foldl_cons]; rw [ih]; split <;> simp [chFeed_server]

/-- The account reset's write moves no server channel (M8a: the listed ones told, a record without a state skipped). -/
theorem commitAccountReset_server {w w' : World} {i : Nat} (h : w.next (.commitAccountReset i) = some w') :
    w'.server = w.server := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨x, _, rfl⟩ := h
  split
  · rw [chFeedIte_fold_server]
  · rfl

/-- Nor does a first launch's write (the channel machine started first). -/
theorem commitFirstLaunch_server {w w' : World} {i : Nat} (h : w.next (.commitFirstLaunch i) = some w') :
    w'.server = w.server := by
  simp only [World.next, Option.map_eq_some_iff] at h
  obtain ⟨x, _, rfl⟩ := h
  split
  · rw [chFeedIte_fold_server]
    split
    · rfl
    · rw [channelsStarted_server]
  · rfl

theorem pts_quiescent {w w' : World} {c : Choice} (hq : c.quiescent = true) (hn : w.next c = some w') :
    PtsKeep w.server w'.server := by
  have same : w'.server = w.server → PtsKeep w.server w'.server := fun h => by unfold PtsKeep; rw [h]
  cases c
  case commitAccountReset i => exact same (commitAccountReset_server hn)
  case commitFirstLaunch i => exact same (commitFirstLaunch_server hn)
  case perform i =>
    -- the batch's commit may mark the channels its page lists delivered (M8b)
    simp only [World.next, Option.map_eq_some_iff] at hn; obtain ⟨e, _, rfl⟩ := hn
    rcases performEffect_server_cases { w with effects := w.effects.eraseIdx i } e with hs | ⟨l, hs⟩
    · exact same hs
    · rw [hs]; exact pts_setDelivered_foldIte _ _
  case answer i =>
    simp only [World.next] at hn; split at hn
    · simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, ha, hn⟩ := hn
      split at hn <;> (subst hn; exact pts_answerOf ha)
    · cases hn
  all_goals simp only [Choice.quiescent, Bool.false_eq_true] at hq
  all_goals simp only [World.next] at hn
  all_goals first
    | (simp only [Option.map_eq_some_iff] at hn; obtain ⟨_, _, rfl⟩ := hn)
    | (split at hn <;> (try simp only [Option.map_eq_some_iff, Option.some.injEq] at hn) <;>
        (try obtain ⟨_, _, rfl⟩ := hn) <;> (try subst hn))
    | skip
  all_goals first
    | (cases hn)
    | exact same rfl
    | (apply same; simp [feed_server, extFeed_server, chFeed_server, extPerformEffect_server,
        chPerformEffect_server, launched_server, chFeed_fold_server]; done)
    | exact pts_answerOf ‹_›
    | exact pts_setDelivered_foldIte _ _
    | exact pts_chAnswerOf ‹_›
    | (unfold PtsKeep; rw [chFeed_server]; exact pts_noteDelivered _ _ _)

theorem delta_keep {w w' : World} (h : PtsKeep w.server w'.server) : w'.delta = w.delta := by
  unfold World.delta
  have : (w'.server.channels.map fun c => dPer c.pts) = (w.server.channels.map fun c => dPer c.pts) := by
    have h1 : (w'.server.channels.map fun c => dPer c.pts) =
        (w'.server.channels.map fun c => (c.id, c.pts)).map fun p => dPer p.2 := by simp [List.map_map, Function.comp_def]
    have h2 : (w.server.channels.map fun c => dPer c.pts) =
        (w.server.channels.map fun c => (c.id, c.pts)).map fun p => dPer p.2 := by simp [List.map_map, Function.comp_def]
    rw [h1, h2, h]
  rw [this]

/-! ### The measure -/

/-- Every channel quiescent step lowers the channel measure (a view's unwatching too: it counts the watches). -/
theorem chMeasure_qstep {w w' : World} (h : Reachable w) {c : Choice} (hc : c.chq = true)
    (hwat : w.chan.watches = [] ∨ c.isUnwatch = true) (hn : w.next c = some w') : w'.chMeasure < w.chMeasure := by
  have hw : c.isUnwatch = false → w.chan.watches = [] := fun hu => by
    rcases hwat with h | h
    · exact h
    · rw [hu] at h; cases h
  cases c <;> simp only [Choice.chq, Bool.false_eq_true] at hc
  · exact chDeliverPush_measure h (hw rfl) hn
  · exact chPerform_measure h hn
  · exact chAnswer_measure h hn
  · exact chDeliver_measure h (hw rfl) hn
  · exact chFire_measure hn
  · exact unwatch_measure h hn
  · exact openChannel_measure h hn

def _root_.Model.World.phi (w : World) : Nat := (w.delta + 1) * w.acct + w.chMeasure

/-- Every quiescent step lowers `Φ`. -/
theorem phi_step {w w' : World} (h : Reachable w) (s : QuiescentStep w w') : w'.phi < w.phi := by
  obtain ⟨c, hq, hwat, hn⟩ := s
  have hd := delta_keep (pts_quiescent hq hn)
  unfold World.phi; rw [hd]
  cases hc : c.chq
  · have ha := acct_step h hq hc hn
    have hw : w.chan.watches = [] := by
      rcases hwat with h' | h'
      · exact h'
      · cases c <;> simp [Choice.isUnwatch, Choice.chq] at h' hc
    have hC := delta_step h hw hq hc hn
    have hm : (w.delta + 1) * (w'.acct + 1) ≤ (w.delta + 1) * w.acct := Nat.mul_le_mul_left _ ha
    rw [Nat.mul_succ] at hm
    omega
  · have ha := acct_channel h hc hn
    have hC := chMeasure_qstep h hc hwat hn
    have hm : (w.delta + 1) * w'.acct ≤ (w.delta + 1) * w.acct := Nat.mul_le_mul_left _ ha
    omega

theorem run_phi {w w' : World} {n : Nat} (h : Reachable w) (r : QuiescentRun w n w') : n ≤ w.phi := by
  induction r with
  | refl => exact Nat.zero_le _
  | step s _ ih =>
    have := phi_step h s
    have := ih (h.step s.step)
    omega

theorem phi_le_bound (w : World) : w.phi ≤ w.bound := by
  have hm := measure_le_bound (w := w)
  have hl : w.latent ≤ 1 := by unfold World.latent; split <;> (try split) <;> omega
  have : (w.delta + 1) * w.acct ≤ (w.delta + 1) * (w.acctBound + 1) :=
    Nat.mul_le_mul_left _ (by unfold World.acct; omega)
  unfold World.phi World.bound; omega

/-- Every quiescent run from a reachable world is at most `World.bound` steps long. -/
theorem quiescent_bounded {w w' : World} {n : Nat} (h : Reachable w) (r : QuiescentRun w n w') : n ≤ w.bound :=
  Nat.le_trans (run_phi h r) (phi_le_bound w)

/-! ### Synced within the bound, from the other two -/

theorem _root_.Model.QuiescentRun.snoc {w w₁ w₂ : World} {n : Nat} (r : QuiescentRun w n w₁) (s : QuiescentStep w₁ w₂) :
    QuiescentRun w (n + 1) w₂ := by
  induction r with
  | refl => exact .step s (.refl _)
  | step s₀ _ ih => exact .step s₀ (ih s)

theorem _root_.Model.QuiescentRun.reachable {w w' : World} {n : Nat} (h : Reachable w) (r : QuiescentRun w n w') : Reachable w' := by
  induction r with
  | refl => exact h
  | step s _ ih => exact ih (h.step s.step)

/-- A run from `w` extends to one that ends with no quiescent step left: each step lowers the room left under the
bound, which no run passes. -/
theorem run_to_terminal {w : World} (h : Reachable w) :
    ∀ m, ∀ w₁ n, QuiescentRun w n w₁ → w.bound - n ≤ m → ∃ n' w', QuiescentRun w n' w' ∧ Terminal w' := by
  intro m
  induction m with
  | zero =>
    intro w₁ n r hm
    refine ⟨n, w₁, r, fun w₂ s => ?_⟩
    have := quiescent_bounded h (r.snoc s)
    omega
  | succ m ih =>
    intro w₁ n r hm
    by_cases ht : Terminal w₁
    · exact ⟨n, w₁, r, ht⟩
    · have : ∃ w₂, QuiescentStep w₁ w₂ := Classical.byContradiction fun hno => ht fun w₂ s => hno ⟨w₂, s⟩
      obtain ⟨w₂, s⟩ := this
      have r' := r.snoc s
      have := quiescent_bounded h r'
      exact ih w₂ (n + 1) r' (by omega)

/-- Quiescence reaches Synced within `World.bound` steps, every member channel too: a run that ends with no quiescent
step left is at most the bound long, and its end is synced. -/
theorem synced_reachable {w : World} (h : Reachable w) :
    ∃ n w', n ≤ w.bound ∧ QuiescentRun w n w' ∧ Synced w' ∧ ∀ c ∈ w'.server.channels, ChannelSynced w' c.id := by
  obtain ⟨n, w', r, ht⟩ := run_to_terminal h w.bound w 0 (.refl w) (Nat.sub_le _ _)
  have hr := r.reachable h
  exact ⟨n, w', quiescent_bounded h r, r, terminal_synced hr ht, fun c hc => channel_terminal_synced hr ht hc⟩

end Proofs
