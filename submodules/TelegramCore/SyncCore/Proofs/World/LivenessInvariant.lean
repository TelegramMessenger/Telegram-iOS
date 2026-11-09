import Proofs.World.ChannelSafety

/-! Liveness, the part that rests on safety alone: a quiescent step leaves the server as it is, and a synced world
stays synced (`synced_stable`). `terminal_synced` (a world with no quiescent step left is synced) trails in M2a
(`Proofs/Trailing.txt`): M1b proved it through a liveness invariant `LInv` over M1b's `step` (git `b79570ff49`,
this file), and the M2a rows it does not cover yet are the poll's read (`readPollInputs`/`pollInputs`, and a fresh
core's projection unknown until it), the chain's end (`endChain`/`chainEnded`), event deliveries as queue entries
(`dispatch`/`dispatched`) and the batch's events queued before its follow-up. M2b re-proves it for the world that also
reaches the reset, a second writer and the legacy inputs. The world runs (`Model/Tests/WorldTests.lean`,
`WorldRunTests`, `run-world.sh`) check convergence meanwhile. -/

namespace Proofs

open Model SyncCore SyncCore.Account

/-- A performed effect leaves the server as it is, or (a first launch's commit with no pages held, M8b) marks the
channels of the page it computes delivered. -/
theorem performEffect_server_cases (w : World) (e : Effect Unit) :
    (w.performEffect e).server = w.server ∨
      ∃ l : List (Nat × Nat × ResetTop), (w.performEffect e).server =
        l.foldl (fun server d => if d.2.2.listed then server.setDelivered d.1 d.2.1 else server) w.server := by
  cases e with
  | commit t p => obtain ⟨o, cw, h⟩ := performEffect_commit w t p; rw [h]; exact .inl rfl
  | endChain t ev => obtain ⟨b, o, cw, h⟩ := performEffect_endChain w t ev; rw [h]; exact .inl rfl
  | firstLaunchCommit t b st =>
    simp only [World.performEffect]; split
    · exact .inl rfl
    · exact .inr ⟨_, rfl⟩
  | _ => exact .inl rfl

theorem performEffect_marks (w : World) (e : Effect Unit) : Marks w.server (w.performEffect e).server := by
  rcases performEffect_server_cases w e with h | ⟨l, h⟩ <;> rw [h]
  · exact Marks.refl _
  · exact marks_setDelivered_listed _ _

theorem extPerformEffect_server (w : World) (e : Effect Unit) : (w.extPerformEffect e).server = w.server := by
  cases e <;> rfl

theorem chPerformEffect_server (w : World) (e : Channels.Effect Unit) : (w.chPerformEffect e).server = w.server := by
  cases e <;> first | rfl | exact feed_server _ _

theorem launched_server (w : World) : w.launched.server = w.server := by
  unfold World.launched; dsimp only; split
  · rw [channelsStarted_server, feed_server]
  · rw [feed_server]

/-- Every transition but a mutation leaves the server's account part as it is; a channel's push or answer, or an
account reset's channel dialogs, move only delivery marks (`Marks`). -/
theorem next_server {w w' : World} {c : Choice} (h : w.next c = some w') :
    (∃ m, c = .mutate m) ∨ Marks w.server w'.server := by
  cases c with
  | mutate m => exact .inl ⟨m, rfl⟩
  | answer i =>
    refine .inr ?_
    simp only [World.next] at h
    split at h
    · rename_i request _
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      simp only [World.answerOf, Option.map_eq_some_iff] at hans
      obtain ⟨_, _, he⟩ := hans
      simp only [Prod.mk.injEq] at he
      have hm : Marks w.server s' := by rw [← he.1, account_answers_keep_server]; exact Marks.refl _
      split <;> exact hm
    · cases h
  | extAnswer i =>
    refine .inr ?_
    simp only [World.next] at h
    split at h
    · rename_i request _
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      simp only [World.answerOf, Option.map_eq_some_iff] at hans
      obtain ⟨_, _, he⟩ := hans
      simp only [Prod.mk.injEq] at he
      show Marks w.server s'
      rw [← he.1, account_answers_keep_server]; exact Marks.refl _
    · cases h
  | chAnswer i =>
    refine .inr ?_
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨⟨s', a⟩, hans, rfl⟩ := h
      exact marks_chAnswerOf hans
    · cases h
  | answerAccountReset i | answerFirstPages i =>
    refine .inr ?_
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact marks_setDelivered_listed _ _
  | perform i =>
    refine .inr ?_
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    exact performEffect_marks { w with effects := w.effects.eraseIdx i } _
  | commitAccountReset i =>
    refine .inr ?_
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    split
    · exact fold_ite_keeps (fun v : World => Marks w.server v.server) (fun _ _ h => h) _ _ _ (Marks.refl _)
    · exact Marks.refl _
  | commitFirstLaunch i =>
    refine .inr ?_
    simp only [World.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h
    split
    · refine fold_ite_keeps (fun v : World => Marks w.server v.server) (fun _ _ h => h) _ _ _ ?_
      split
      · exact Marks.refl _
      · exact channelsStarted_keeps (fun v : World => Marks w.server v.server) (fun _ _ h => h) (Marks.refl _)
    · exact Marks.refl _
  | chDeliverPush i =>
    refine .inr ?_
    simp only [World.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨_, _, rfl⟩ := h
      rw [chFeed_server]; exact marks_noteDelivered _ _ _
    · cases h
  | _ =>
    refine .inr ?_
    simp only [World.next] at h
    repeat
      first
      | (simp only [Option.map_eq_some_iff] at h; obtain ⟨_, _, h⟩ := h)
      | (simp only [Option.some.injEq] at h)
      | (split at h)
    all_goals first
      | (subst h; simp only [feed_server, extFeed_server, chFeed_server, chFeed_fold_server,
          extPerformEffect_server, chPerformEffect_server, launched_server]; exact Marks.refl _)
      | (subst h; exact Marks.refl _)
      | cases h

theorem _root_.Model.QuiescentStep.step {w w' : World} (s : QuiescentStep w w') : Step w w' := by
  obtain ⟨c, _, _, h⟩ := s; exact ⟨c, h⟩

/-- A quiescent step leaves the server's account part as it is. -/
theorem quiescent_server {w w' : World} (s : QuiescentStep w w') : Marks w.server w'.server := by
  obtain ⟨c, hq, _, h⟩ := s
  rcases next_server h with ⟨m, rfl⟩ | h
  · cases hq
  · exact h

theorem synced_pts {w : World} (hs : Synced w) : w.store.pts = w.server.pts := by
  unfold Store.pts; rw [hs.1]; rfl

/-- Synced is Agrees at the server's pts (a store without a state has pts 0, below every server's). -/
theorem synced_of_agrees {w : World} (inv : Inv w) (hp : w.store.pts = w.server.pts) : Synced w := by
  obtain ⟨shape, _, hreach⟩ := inv.shape
  have h1 : 1 ≤ w.server.pts := (log_chain hreach).bounds.1
  refine ⟨?_, fun id => inv.agrees.1 id (fun e he hlt => ?_)⟩
  · cases hst : w.store.state with
    | none => rw [pts_of_none hst] at hp; omega
    | some st =>
      have : w.store.pts = st.pts := by unfold Store.pts; rw [hst]; rfl
      simp only [Option.map_some, Option.some.injEq]; omega
  · have := ((log_chain hreach).bounds.2 e he).2; omega

/-- Synced stays once reached while no answered account reset waits to be written: that write installs its reply pts,
which may be below the server's (the follow-up difference brings the store back). -/
theorem synced_stable {w w' : World} (h : Reachable w) (hs : Synced w) (hr : w.accountResetAnswers = [])
    (s : QuiescentStep w w') : Synced w' := by
  have inv' := inv_of_reachable (h.step s.step)
  have hle : w.store.pts ≤ w'.store.pts := by
    rcases pts_monotone h s.step with hle | ⟨x, hx, _⟩
    · exact hle
    · rw [hr] at hx; cases hx
  have hser := quiescent_server s
  apply synced_of_agrees inv'
  have := inv'.store.ptsLe
  have := synced_pts hs
  have := hser.1.pts
  omega

end Proofs
