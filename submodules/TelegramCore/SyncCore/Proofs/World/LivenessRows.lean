import Proofs.World.LivenessCore

/-! The inbox facts the rows need beside `LInv` (`LInbox`): at most one item is on its way for the app, and what a
read, a rejected commit or a reset hands the core is a state at most the store's. Every move keeps them. -/

namespace Proofs

open Model SyncCore SyncCore.Account

/-- What an inbox input hands the core is a state at pts 1 at least and at most `n` (the store's pts), or none (a
store without a state, M8a); a rejected commit carries one; no commit is discarded. -/
def InOk (n : Nat) : Input Unit → Prop
  | .pollInputs _ i => ∀ p, i.stored = some p → 1 ≤ p.pts ∧ p.pts ≤ n
  | .committed _ (.rejected f) => ∃ p, f = some p ∧ 1 ≤ p.pts ∧ p.pts ≤ n
  | .committed _ .discarded => False
  | .resetDone _ st => ∀ p, st = some p → 1 ≤ p.pts ∧ p.pts ≤ n
  | _ => True

theorem InOk.mono {n m : Nat} {x : Input Unit} (h : InOk n x) (hle : n ≤ m) : InOk m x := by
  cases x with
  | pollInputs t i => exact fun p hp => ⟨(h p hp).1, by have := (h p hp).2; omega⟩
  | committed t r =>
    cases r with
    | rejected f => obtain ⟨p, h1, h2, h3⟩ := h; exact ⟨p, h1, h2, by omega⟩
    | discarded => exact h
    | applied => trivial
  | resetDone t st => exact fun p hp => ⟨(h p hp).1, by have := (h p hp).2; omega⟩
  | _ => trivial

/-- A store's own state, as an input hands it: at pts 1 at least when the store has one. -/
theorem stateOk_of {S : Store} (hpos : S.state.isSome = true → 1 ≤ S.pts) :
    ∀ p, S.state = some p → 1 ≤ p.pts ∧ p.pts ≤ S.pts := by
  intro p hp
  have h1 := hpos (by rw [hp]; rfl)
  rw [pts_of_state hp] at h1 ⊢
  exact ⟨h1, Nat.le_refl _⟩

structure LInbox (w : World) : Prop where
  one : w.items.length ≤ 1
  ok : ∀ x ∈ w.inbox, InOk w.store.pts x

/-! ### The item count through the list moves -/

theorem lt_of_getElem? {α : Type} {l : List α} {i : Nat} {x : α} (h : l[i]? = some x) : i < l.length :=
  (List.getElem?_eq_some_iff.mp h).1

theorem length_filterMap_split {α β : Type} (l1 l2 : List α) (x : α) (f : α → Option β) :
    ((l1 ++ x :: l2).filterMap f).length = ((l1 ++ l2).filterMap f).length + (if (f x).isSome then 1 else 0) := by
  simp only [List.filterMap_append, List.filterMap_cons, List.length_append]
  cases f x <;> simp <;> omega

theorem itemsLen_perform {w : World} {i : Nat} {e : Effect Unit} (he : w.effects[i]? = some e) :
    ({ w with effects := w.effects.eraseIdx i }.performEffect e).items.length = w.items.length := by
  obtain ⟨l1, l2, h1, h2⟩ := split_at he
  have hl := length_filterMap_split l1 l2 e Effect.item?
  cases e
  case endChain t ev =>
    obtain ⟨b, cs, cw, heq⟩ := endChain_shape { w with effects := w.effects.eraseIdx i } t ev
    rw [heq]; unfold endChainAs
    simp only [World.items, List.length_append, List.length_map, List.filterMap_append, List.filterMap_cons,
      List.filterMap_nil, Input.item?]
    rw [h2, h1]
    simp only [Effect.item?, Option.isSome_some, ite_true] at hl
    simp only [List.length_append, List.length_cons, List.length_nil]
    omega
  case firstLaunchCommit t b st =>
    obtain ⟨tops, ps, s', cw, _, heq⟩ :=
      performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
    rw [heq]
    simp only [World.items, List.length_append, List.length_map]
    rw [h2, h1]
    simp only [Effect.item?, Option.isSome_some, ite_true] at hl
    simp only [List.length_append, List.length_cons, List.length_nil]
    omega
  all_goals simp only [World.performEffect, World.withChannelsOf, World.items, List.length_append, List.length_map, List.filterMap_append,
    List.filterMap_cons, List.filterMap_nil, Input.item?] <;> rw [h2, h1] <;>
    simp only [Effect.item?, Option.isSome_some, Option.isSome_none, ite_true, Bool.false_eq_true, ite_false] at hl <;>
    (try simp only [List.length_append, List.length_cons, List.length_nil, List.length_map]) <;> omega

theorem itemsLen_reply {w : World} {i : Nat} {t : Token} {r : Request} (hr : w.requests[i]? = some (t, r))
    (s' : Server) (a : Answer Unit) :
    ({ w with server := s', requests := w.requests.eraseIdx i, inbox := w.inbox ++ [Input.answered t a] } : World).items.length =
      w.items.length := by
  have hlt := lt_of_getElem? hr
  simp only [World.items, List.length_append, List.length_map, List.filterMap_append, List.filterMap_cons,
    List.filterMap_nil, Input.item?, List.length_cons, List.length_nil, List.length_eraseIdx_of_lt hlt]
  omega

theorem itemsLen_fire {w : World} {i : Nat} {t : Token} (ht : w.timers[i]? = some t) :
    ({ w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [Input.timerFired t] } : World).items.length =
      w.items.length := by
  have hlt : i < w.timers.length := lt_of_getElem? ht
  simp only [World.items, List.length_append, List.length_map, List.filterMap_append, List.filterMap_cons,
    List.filterMap_nil, Input.item?, List.length_cons, List.length_nil, List.length_eraseIdx_of_lt hlt]
  omega

theorem itemsLen_answerReset {w : World} {i : Nat} {x : Token × Nat} (hx : w.accountResets[i]? = some x)
    (tops : List ResetTop) :
    ({ w with accountResets := w.accountResets.eraseIdx i,
               accountResetAnswers := w.accountResetAnswers ++ [(x.1, x.2, tops)] } : World).items.length =
      w.items.length := by
  have hlt : i < w.accountResets.length := lt_of_getElem? hx
  simp only [World.items, List.length_append, List.length_map, List.length_cons, List.length_nil,
    List.length_eraseIdx_of_lt hlt]
  omega

theorem itemsLen_commitReset {w : World} {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) (store : Store) (stored : Option AccountState) :
    ({ w with store := store, accountResetAnswers := w.accountResetAnswers.eraseIdx i,
               inbox := w.inbox ++ [Input.resetDone x.1 stored] } : World).items.length = w.items.length := by
  have hlt : i < w.accountResetAnswers.length := lt_of_getElem? hx
  simp only [World.items, List.length_append, List.length_map, List.filterMap_append, List.filterMap_cons,
    List.filterMap_nil, Input.item?, List.length_cons, List.length_nil, List.length_eraseIdx_of_lt hlt]
  omega

theorem one_le_length {α : Type} {l : List α} {x : α} (h : x ∈ l) : 1 ≤ l.length := by
  cases l with
  | nil => cases h
  | cons => simp

/-! ### The moves that feed no core -/

theorem linbox_congr {w w' : World} (B : LInbox w) (hlen : w'.items.length ≤ w.items.length)
    (hi : ∀ x ∈ w'.inbox, x ∈ w.inbox) (hpts : w.store.pts ≤ w'.store.pts) : LInbox w' :=
  ⟨Nat.le_trans hlen B.one, fun x hx => (B.ok x (hi x hx)).mono hpts⟩

theorem linbox_add {w w' : World} (B : LInbox w) (hlen : w'.items.length ≤ w.items.length) {y : Input Unit}
    (hi : w'.inbox = w.inbox ++ [y]) (hpts : w.store.pts ≤ w'.store.pts) (hy : InOk w'.store.pts y) : LInbox w' := by
  refine ⟨Nat.le_trans hlen B.one, fun x hx => ?_⟩
  rw [hi] at hx
  rcases mem_append_one hx with hx | rfl
  · exact (B.ok x hx).mono hpts
  · exact hy

theorem linbox_initial {shape : Shape} (baseDate : Nat) (limits : Limits) (policy : Account.Policy)
    (ptsTotalLimit : Option Nat) : LInbox (World.initial shape baseDate limits policy ptsTotalLimit) :=
  ⟨by simp [World.items, World.initial], fun x hx => by simp [World.initial] at hx⟩

theorem linbox_fresh {shape : Shape} (baseDate : Nat) (limits : Limits) (policy : Account.Policy)
    (ptsTotalLimit : Option Nat) (resetPage : Nat) :
    LInbox (World.fresh shape baseDate limits policy ptsTotalLimit resetPage) :=
  ⟨by simp [World.items, World.fresh, World.initial], fun x hx => by simp [World.fresh, World.initial] at hx⟩

theorem linbox_kill {w : World} : LInbox w.killed :=
  ⟨by simp [World.items, World.killed], fun x hx => by simp [World.killed] at hx⟩

/-- The store's state is set: its pts is at least 1. -/
theorem state_of_pts {store : Store} (h : 1 ≤ store.pts) : ∃ p, store.state = some p ∧ p.pts = store.pts := by
  unfold Store.pts at h ⊢
  cases hs : store.state with
  | none => rw [hs] at h; simp at h
  | some p => exact ⟨p, rfl, rfl⟩

theorem linbox_perform {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {e : Effect Unit}
    (he : w.effects[i]? = some e) : LInbox ({ w with effects := w.effects.eraseIdx i }.performEffect e) := by
  have hlen := itemsLen_perform he
  have hmem : e ∈ w.effects := List.mem_of_getElem? he
  have hok := stateOk_of L.ptsPos
  refine ⟨by rw [hlen]; exact B.one, fun x hx => ?_⟩
  cases e with
  | commit t p =>
    obtain ⟨c, hcore⟩ := core_of_mem L.inv.app hmem
    obtain ⟨shape, _, hreach⟩ := L.inv.shape
    have facts := commit_ok hreach L.inv.store ((L.inv.app.inv c hcore).commitHead t p hmem).2
    have hup : w.store.pts ≤ (w.store.commit p).store.pts := facts.2.2.2.2.1
    simp only [World.performEffect, World.withChannelsOf] at hx ⊢
    rcases mem_append_one hx with hx | rfl
    · exact (B.ok x hx).mono hup
    · by_cases hg : p.guard.holds w.store.state = true
      · simp [Store.commit, hg, InOk]
      · have h1 : (w.store.commit p).result = .rejected w.store.state := by simp [Store.commit, hg]
        have h2 : (w.store.commit p).store = w.store := by simp [Store.commit, hg]
        -- the head is the commit, so the core has a projection, so the store has a state
        have lc := L.core c hcore
        obtain ⟨after, hrun, _⟩ := lc.planMatches t p hmem
        obtain ⟨b, hb⟩ : ∃ b, c.stored = some b := by
          cases hs : c.stored with
          | some b => exact ⟨b, rfl⟩
          | none =>
            exfalso
            unfold State.running? at hrun
            cases hq : c.queue with
            | nil => rw [hq] at hrun; cases hrun
            | cons x rest =>
              rw [hq] at hrun
              obtain ⟨ev, _, h⟩ := lc.storedPoll hs _ _ hq
              obtain ⟨op, r⟩ := x
              simp only [List.head?_cons, Option.bind_some] at hrun
              simp only at h; rw [hrun] at h; simp [NoBasis] at h
        obtain ⟨st, hst⟩ : ∃ st, w.store.state = some st := by
          cases hs : w.store.state with
          | some st => exact ⟨st, rfl⟩
          | none => have := lc.projNone hs; rw [hb] at this; cases this
        rw [h1, h2]
        exact ⟨st, hst, (hok st hst).1, by rw [store_pts_channels]; exact (hok st hst).2⟩
  | readPollInputs t =>
    simp only [World.performEffect] at hx ⊢
    rcases mem_append_one hx with hx | rfl
    · exact B.ok x hx
    · exact hok
  | firstLaunchCommit t b st =>
    obtain ⟨tops, ps, s', cw, _, heq⟩ :=
      performEffect_firstLaunchCommit_shape { w with effects := w.effects.eraseIdx i } t b st
    rw [heq] at hx ⊢
    exact B.ok x hx
  | send | startTimer | waitBeforeReset | resetAccount | barrierPassed | status =>
    simp only [World.performEffect] at hx ⊢; exact B.ok x hx
  | replayPrebuilt | dispatch | runCustom | probe =>
    simp only [World.performEffect] at hx ⊢
    rcases mem_append_one hx with hx | rfl
    · exact B.ok x hx
    · trivial
  | endChain t ev =>
    obtain ⟨b, cs, cw, heq⟩ := endChain_shape { w with effects := w.effects.eraseIdx i } t ev
    rw [heq] at hx ⊢; unfold endChainAs at hx ⊢
    rcases mem_append_one hx with hx | rfl
    · exact (B.ok x hx).mono (Nat.le_refl _)
    · trivial

theorem linbox_reply {w : World} (B : LInbox w) {i : Nat} {t : Token} {r : Request} (hr : w.requests[i]? = some (t, r))
    (s' : Server) (a : Answer Unit) :
    LInbox ({ w with server := s', requests := w.requests.eraseIdx i, inbox := w.inbox ++ [Input.answered t a] } : World) :=
  linbox_add B (Nat.le_of_eq (itemsLen_reply hr _ _)) rfl (Nat.le_refl _) trivial

theorem itemsLen_answerBatch {w : World} {i : Nat} {t : Token} {r : Request} (hr : w.requests[i]? = some (t, r))
    (s' : Server) (st : AccountState) :
    ({ w with server := s', requests := w.requests.eraseIdx i,
               firstLaunches := w.firstLaunches ++ [(t, st)] } : World).items.length = w.items.length := by
  have hlt : i < w.requests.length := lt_of_getElem? hr
  simp only [World.items, List.length_append, List.length_map, List.length_cons, List.length_nil,
    List.length_eraseIdx_of_lt hlt]
  omega

/-- The batch's state (M8b): its request's item moves to it, the inbox as it was. -/
theorem linbox_answerBatch {w : World} (B : LInbox w) {i : Nat} {t : Token} {r : Request}
    (hr : w.requests[i]? = some (t, r)) (s' : Server) (st : AccountState) :
    LInbox ({ w with server := s', requests := w.requests.eraseIdx i,
                     firstLaunches := w.firstLaunches ++ [(t, st)] } : World) :=
  linbox_congr B (Nat.le_of_eq (itemsLen_answerBatch hr _ _)) (fun x hx => hx) (Nat.le_refl _)

theorem linbox_fire {w : World} (B : LInbox w) {i : Nat} {t : Token} (ht : w.timers[i]? = some t) :
    LInbox ({ w with timers := w.timers.eraseIdx i, inbox := w.inbox ++ [Input.timerFired t] } : World) :=
  linbox_add B (Nat.le_of_eq (itemsLen_fire ht)) rfl (Nat.le_refl _) trivial

theorem linbox_answerReset {w : World} (B : LInbox w) {i : Nat} {x : Token × Nat} (hx : w.accountResets[i]? = some x)
    (tops : List ResetTop) (s' : Server) (cw : ChannelWorld) : LInbox (answerResetW w i x tops s' cw) :=
  linbox_congr B (Nat.le_of_eq (itemsLen_answerReset hx _)) (fun x hx => hx) (Nat.le_refl _)

/-- The reset's write: its answer is the one item, so no other input waits in the inbox, and the reset's own result is
the store's state. -/
theorem linbox_commitReset {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) {S : Store} (hS : S.state = (w.store.accountResetWrite x.2.2 x.2.1).state)
    (cw : ChannelWorld) : LInbox (commitResetW w i x S cw) := by
  have hlen : (commitResetW w i x S cw).items.length = w.items.length := itemsLen_commitReset hx S S.state
  have hmem : x ∈ w.accountResetAnswers := List.mem_of_getElem? hx
  refine ⟨by rw [hlen]; exact B.one, fun y hy => ?_⟩
  rcases mem_append_one hy with hy | rfl
  · exfalso
    have h1 : 1 ≤ (w.inbox.filterMap Input.item?).length := by
      obtain ⟨k, hk⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens y hy)
      cases y <;> simp [Input.token?] at hk <;>
        exact one_le_length (List.mem_filterMap.mpr ⟨_, hy, rfl⟩)
    have h2 : 1 ≤ w.accountResetAnswers.length := one_le_length hmem
    have := B.one
    simp only [World.items, List.length_append, List.length_map] at this
    omega
  · intro p hp
    have hP : 1 ≤ x.2.1 := L.replyPos _ (.inr (.inr (.inr (.inr ⟨x.1, x.2.2, by simpa using hmem⟩))))
    have hp' : S.state = some p := hp
    have hpS : S.pts = p.pts := pts_of_state hp'
    rw [hS] at hp'
    -- The write's pts is the reply's, or past its answer the stored one, above it (phase C2).
    have hge : x.2.1 ≤ p.pts := by
      by_cases hpast : x.2.1 < w.store.pts
      · have he : w.store.accountResetWrite x.2.2 x.2.1 = w.store.resetPastTo x.2.2 := if_pos hpast
        rw [he] at hp'
        have hpp : (w.store.resetPastTo x.2.2).pts = w.store.pts := resetPastTo_pts _ _
        have := pts_of_state hp'
        omega
      · have he : w.store.accountResetWrite x.2.2 x.2.1 = w.store.resetTo x.2.2 x.2.1 := if_neg hpast
        have hr : (w.store.resetTo x.2.2 x.2.1).state = w.store.state.map fun s => { s with pts := x.2.1 } := rfl
        rw [he, hr] at hp'
        cases hs0 : w.store.state with
        | none => rw [hs0] at hp'; cases hp'
        | some s0 =>
          rw [hs0] at hp'; simp only [Option.map_some, Option.some.injEq] at hp'; subst hp'; exact Nat.le_refl _
    exact ⟨by omega, Nat.le_of_eq hpS.symm⟩

theorem itemsLen_answerFirstPages {w : World} {i : Nat} {x : Token × AccountState}
    (hx : w.firstLaunches[i]? = some x) (ps : List (Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop)))
    (s' : Server) : (answerFirstW w i x ps s').items.length = w.items.length := by
  have hlt : i < w.firstLaunches.length := lt_of_getElem? hx
  simp only [answerFirstW, World.items, List.length_append, List.length_map, List.filterMap_append,
    List.filterMap_cons, List.filterMap_nil, Input.item?, List.length_cons, List.length_nil,
    List.length_eraseIdx_of_lt hlt]
  omega

theorem itemsLen_commitFirstLaunch {w : World} {i : Nat} {x : Token × AccountState × List ResetTop}
    (hx : w.firstLaunchAnswers[i]? = some x) (store : Store) (stored : Option AccountState) :
    ({ w with store := store, firstLaunchAnswers := w.firstLaunchAnswers.eraseIdx i,
               inbox := w.inbox ++ [Input.resetDone x.1 stored] } : World).items.length = w.items.length := by
  have hlt : i < w.firstLaunchAnswers.length := lt_of_getElem? hx
  simp only [World.items, List.length_append, List.length_map, List.filterMap_append, List.filterMap_cons,
    List.filterMap_nil, Input.item?, List.length_cons, List.length_nil, List.length_eraseIdx_of_lt hlt]
  omega

theorem linbox_answerFirstPages {w : World} (B : LInbox w) {i : Nat} {x : Token × AccountState}
    (hx : w.firstLaunches[i]? = some x) (ps : List (Token × AccountState × List ResetTop × List (Nat × Nat × ResetTop)))
    (s' : Server) : LInbox (answerFirstW w i x ps s') :=
  linbox_add B (Nat.le_of_eq (itemsLen_answerFirstPages hx _ _)) rfl (Nat.le_refl _) trivial

/-- A first launch's reset taken (M8a): its answer is the one item, so no other input waits in the inbox, and its
result is the store's state. -/
theorem linbox_commitFirstW {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {x : Token × AccountState × List ResetTop}
    (hx : w.firstLaunchAnswers[i]? = some x) {S : Store} (hpos : S.state.isSome = true → 1 ≤ S.pts)
    (cw : ChannelWorld) : LInbox (commitFirstW w i x S cw) := by
  have hlen : (commitFirstW w i x S cw).items.length = w.items.length := itemsLen_commitFirstLaunch hx S S.state
  have hmem : x ∈ w.firstLaunchAnswers := List.mem_of_getElem? hx
  refine ⟨by rw [hlen]; exact B.one, fun y hy => ?_⟩
  rcases mem_append_one hy with hy | rfl
  · exfalso
    have h1 : 1 ≤ (w.inbox.filterMap Input.item?).length := by
      obtain ⟨k, hk⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens y hy)
      cases y <;> simp [Input.token?] at hk <;>
        exact one_le_length (List.mem_filterMap.mpr ⟨_, hy, rfl⟩)
    have h2 : 1 ≤ w.firstLaunchAnswers.length := one_le_length hmem
    have := B.one
    simp only [World.items, List.length_append, List.length_map] at this
    omega
  · exact stateOk_of hpos

/-- An account reset over a store without a state writes nothing: its result is the store's state. -/
theorem linbox_commitResetSkip {w : World} (L : LInv w) (B : LInbox w) {i : Nat} {x : Token × Nat × List ResetTop}
    (hx : w.accountResetAnswers[i]? = some x) (cw : ChannelWorld) : LInbox (commitResetW w i x w.store cw) := by
  have hlen : (commitResetW w i x w.store cw).items.length = w.items.length :=
    itemsLen_commitReset hx w.store w.store.state
  have hmem : x ∈ w.accountResetAnswers := List.mem_of_getElem? hx
  refine ⟨by rw [hlen]; exact B.one, fun y hy => ?_⟩
  rcases mem_append_one hy with hy | rfl
  · exfalso
    have h1 : 1 ≤ (w.inbox.filterMap Input.item?).length := by
      obtain ⟨k, hk⟩ := Option.isSome_iff_exists.mp (L.inv.app.tokens y hy)
      cases y <;> simp [Input.token?] at hk <;>
        exact one_le_length (List.mem_filterMap.mpr ⟨_, hy, rfl⟩)
    have h2 : 1 ≤ w.accountResetAnswers.length := one_le_length hmem
    have := B.one
    simp only [World.items, List.length_append, List.length_map] at this
    omega
  · exact stateOk_of L.ptsPos

/-! ### Starting the head, every queue -/

theorem no_commit_of_items_nil {W : World} (h : W.items = []) (t : Token) (p : WritePlan Unit) :
    Effect.commit t p ∉ W.effects :=
  not_mem_of_items_nil_effect h (x := (t, .commit)) rfl

theorem no_prebuilt_of_items_nil {W : World} (h : W.items = []) (t : Token) (f : Unit) :
    Effect.replayPrebuilt t f ∉ W.effects :=
  not_mem_of_items_nil_effect h (x := (t, .commit)) rfl

/-- A core with an empty queue, in a world with no item on its way. -/
theorem lcore_empty {W : World} {s : State Unit} (hq : s.queue = []) (hitems : W.items = [])
    (hproj : ∀ p, s.stored = some p → p.pts ≤ W.store.pts) (hsome : ∃ b, s.stored = some b)
    (hnone : W.store.state = none → s.stored = none) : LCore W s := by
  have hrun : s.running? = none := by unfold State.running?; rw [hq]; rfl
  refine ⟨fun x hx => (by rw [hq] at hx; cases hx), fun h => absurd hq h, fun x hx => (by rw [hitems] at hx; cases hx),
    fun ρ h => (by rw [hrun] at h; cases h), (by rw [hq]; simp), fun p hp _ => hproj p hp, ?_, ?_, ?_,
    fun _ x rest h => (by rw [hq] at h; cases h), ?_, fun hn => (by obtain ⟨b, hb⟩ := hsome; rw [hb] at hn; cases hn),
    hnone⟩
  · intro t b l f h; rcases h with h | h <;> rw [hrun] at h <;> cases h
  · intro t p hm; exact absurd hm (no_commit_of_items_nil hitems t p)
  · intro t f hm; exact absurd hm (no_prebuilt_of_items_nil hitems t f)
  · intro t ev fp _ after h; rw [hrun] at h; cases h

theorem barrierCount_rotate (b : Entry Unit) (q : List (Entry Unit)) :
    ((q ++ [b]).filter Entry.isBarrier).length = ((b :: q).filter Entry.isBarrier).length := by
  simp only [List.filter_append, List.length_append, List.filter_cons, List.filter_nil]
  split <;> simp <;> omega

/-- `start` on any queue `StartPre` allows: empty, a barrier alone (it probes), a barrier with entries behind it (it
steps aside and the next one starts), or another head. -/
theorem start_ok {w W : World} {s : State Unit} (P : StartPre w s) {E₀ : List (Effect Unit)} (h₀ : Inert E₀)
    (A : After w W (E₀ ++ s.start.effects.toList)) : LCore W s.start.state ∧ CoverMap w W s s.start.state := by
  cases hq : s.queue with
  | nil =>
    rw [start_nil hq] at A ⊢
    have hitems : W.items = [] := by
      rw [items_after P.noItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers]
      simp only [Stepped.none, List.append_nil, Array.toList_empty]; exact h₀.1
    have hsome : ∃ b, s.stored = some b := by
      cases hs : s.stored with
      | some b => exact ⟨b, rfl⟩
      | none => exact absurd hq (P.storedQueued hs)
    exact ⟨lcore_empty hq hitems (fun p hp => A.store ▸ P.projLe p hp) hsome (fun h => P.projNone (A.store ▸ h)),
      fun e _ x hx => by rw [hq] at hx; cases hx⟩
  | cons x rest =>
    have hx := P.headIdle x rest hq
    by_cases hb : x.isBarrier = true
    · obtain ⟨op, r⟩ := x
      simp only at hx; subst hx
      obtain ⟨subs, inc, rfl⟩ : ∃ subs inc, op = .stateBarrier subs inc := by
        cases op <;> simp [Entry.isBarrier] at hb ⊢
      have hsome : ∃ b, s.stored = some b := by
        cases hs : s.stored with
        | some b => exact ⟨b, rfl⟩
        | none => obtain ⟨ev, h⟩ := P.storedPoll hs _ _ hq; cases h
      cases rest with
      | nil =>
        rw [start_barrier_alone hq] at A ⊢
        refine ⟨newHead_ok (op := .stateBarrier subs inc) (r := .probe ⟨s.nextToken⟩) rfl (fun _ h => by cases h)
          trivial ?_ P.noItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers A.store ?_ ?_ ?_
          (fun p hp _ => P.projLe p hp) ?_ ?_ (fun h => P.projNone h), ?_⟩
        · simp [List.filter_cons, Entry.isBarrier]
        · simp only [List.filterMap_append, h₀.1]; rfl
        · intro t p hm; rcases List.mem_append.mp hm with hm | hm
          · exact absurd hm (h₀.2.1 t p)
          · simp at hm
        · intro t f hm; rcases List.mem_append.mp hm with hm | hm
          · exact absurd hm (h₀.2.2 t f)
          · simp at hm
        · intro t b l f h; rcases h with h | h <;> cases h
        · intro hn; obtain ⟨b, hb⟩ := hsome; simp only at hn; rw [hb] at hn; cases hn
        · intro e _ y hy hcov
          rw [hq] at hy; simp only [List.mem_singleton] at hy; subst hy
          simp [EntryCovers] at hcov
      | cons y rest' =>
        rw [start_barrier_rest hq] at A ⊢
        have hall : Idle (⟨.stateBarrier subs inc, none⟩ :: y :: rest') := by
          intro z hz
          rcases List.mem_cons.mp hz with rfl | hz
          · rfl
          · have := P.tailIdle; rw [hq] at this; exact this z hz
        have hyb : y.isBarrier = false := by
          have := P.barriers; rw [hq] at this
          cases hyb : y.isBarrier
          · rfl
          · exfalso
            rw [List.filter_cons_of_pos (by rfl), List.filter_cons_of_pos hyb] at this
            simp only [List.length_cons] at this; omega
        have P' : StartPre w ({ s with queue := y :: rest' ++ [⟨.stateBarrier subs inc, none⟩] } : State Unit) :=
          ⟨fun z hz => hall z (by
              simp only [List.cons_append, List.drop_one, List.tail_cons, List.mem_append, List.mem_singleton] at hz
              rcases hz with hz | rfl
              · exact List.mem_cons_of_mem _ (List.mem_cons_of_mem _ hz)
              · exact List.mem_cons_self ..),
            fun z r' h => by
              simp only [List.cons_append, List.cons.injEq] at h; obtain ⟨rfl, _⟩ := h
              exact hall _ (List.mem_cons_of_mem _ (List.mem_cons_self ..)),
            by
              have := P.barriers; rw [hq] at this
              show ((y :: rest' ++ [_]).filter Entry.isBarrier).length ≤ 1
              rw [barrierCount_rotate]; exact this,
            P.noItems, P.projLe,
            fun hn => (by obtain ⟨b, hb⟩ := hsome; simp only at hn; rw [hb] at hn; cases hn),
            fun hn => (by obtain ⟨b, hb⟩ := hsome; simp only at hn; rw [hb] at hn; cases hn), P.projNone⟩
        obtain ⟨lc, cm⟩ := startPlain_ok P' h₀ A rfl hyb
        refine ⟨lc, fun e hlt z hz hcov => cm e hlt z ?_ (entryCovers_idle (hall z (hq ▸ hz)) hcov)⟩
        rw [hq] at hz
        rcases List.mem_cons.mp hz with rfl | hz
        · exact List.mem_append_right _ (List.mem_singleton_self _)
        · exact List.mem_append_left _ hz
    · have hnb : x.isBarrier = false := by simpa using hb
      rw [start_plain hq (.inl hnb)] at A ⊢
      exact startPlain_ok P h₀ A hq hnb

/-! ### Queue operations: what an idle queue keeps -/

/-- An idle entry covers by its op alone: neither the inbox nor the core's projection counts. -/
theorem entryCovers_idle' {i i' : List (Input Unit)} {c c' : State Unit} {x : Entry Unit} {e : LogEntry}
    (hx : x.running = none) (h : EntryCovers i c x e) : EntryCovers i' c' x e := by
  obtain ⟨op, r⟩ := x
  simp only at hx; subst hx
  cases op <;> simp only [EntryCovers] at h ⊢ <;> exact h

theorem fetch_covers (i : List (Input Unit)) (c : State Unit) (ev : Array Unit) (e : LogEntry) :
    EntryCovers i c ⟨.fetchDifference ev, none⟩ e := trivial

theorem gapWait_covers (i : List (Input Unit)) (c : State Unit) (r : Option (Running Unit)) (e : LogEntry) :
    EntryCovers i c ⟨.gapWait, r⟩ e := by cases r <;> trivial

theorem barrierCount_cons (x : Entry Unit) (q : List (Entry Unit)) (hx : x.isBarrier = false) :
    ((x :: q).filter Entry.isBarrier).length = (q.filter Entry.isBarrier).length := by
  rw [List.filter_cons_of_neg (by simp [hx])]

theorem barrierCount_append (q : List (Entry Unit)) (x : Entry Unit) (hx : x.isBarrier = false) :
    ((q ++ [x]).filter Entry.isBarrier).length = (q.filter Entry.isBarrier).length := by
  simp [List.filter_append, List.filter_cons, hx]

theorem barrierCount_tail (q : List (Entry Unit)) :
    ((q.drop 1).filter Entry.isBarrier).length ≤ (q.filter Entry.isBarrier).length := by
  cases q with
  | nil => simp
  | cons x q => simp only [List.drop_one, List.tail_cons, List.filter_cons]; split <;> simp

theorem mem_insertBefore_of {entry x : Entry Unit} : ∀ {q : List (Entry Unit)}, x ∈ q → x ∈ insertBefore entry q
  | [], h => by cases h
  | y :: rest, h => by
    unfold insertBefore
    split
    · rcases List.mem_cons.mp h with rfl | h
      · exact List.mem_cons_self ..
      · exact List.mem_cons_of_mem _ (mem_insertBefore_of h)
    · exact List.mem_cons_of_mem _ h

theorem barrierCount_insertBefore (entry : Entry Unit) (he : entry.isBarrier = false) :
    ∀ q : List (Entry Unit), ((insertBefore entry q).filter Entry.isBarrier).length = (q.filter Entry.isBarrier).length
  | [] => by simp [insertBefore, List.filter_cons, he]
  | y :: rest => by
    unfold insertBefore
    split
    · simp only [List.filter_cons]; split <;> simp [barrierCount_insertBefore entry he rest]
    · rw [barrierCount_cons _ _ he]

theorem insertEvents_queue (s : State Unit) (ev : Array Unit) :
    (∀ x ∈ s.queue, x ∈ (s.insertEvents ev).queue) ∧
      ((s.insertEvents ev).queue.filter Entry.isBarrier).length = (s.queue.filter Entry.isBarrier).length ∧
      (s.insertEvents ev).stored = s.stored := by
  unfold State.insertEvents
  split
  · exact ⟨fun x hx => hx, rfl, rfl⟩
  · exact ⟨fun x hx => mem_insertBefore_of hx, barrierCount_insertBefore _ rfl _, rfl⟩

theorem idle_insertEvents (s : State Unit) (ev : Array Unit) (h : Idle s.queue) : Idle (s.insertEvents ev).queue := by
  unfold State.insertEvents
  split
  · exact h
  · exact idle_insertBefore _ rfl _ h

/-- Every entry of the queue a replace leaves, but the new op, is of the old queue or the merged barrier. -/
theorem barrierCount_replaceWith (s : State Unit) (ev : Array Unit) (h : Idle s.queue) :
    ((s.replaceWith (.fetchDifference ev)).queue.filter Entry.isBarrier).length ≤ 1 := by
  unfold State.replaceWith
  have h1 : s.queue.filter (·.running.isSome) = [] := filter_running_of_idle h
  have hk : ∀ x ∈ s.queue.filter Entry.keptQueued, x.isBarrier = false := by
    intro x hx; have := (List.mem_filter.mp hx).2
    obtain ⟨op, r⟩ := x; cases r <;> cases op <;> simp_all [Entry.keptQueued, Entry.isBarrier]
  have hp : ∀ x ∈ s.queue.filter Entry.queuedPrebuilt, x.isBarrier = false := by
    intro x hx; have := (List.mem_filter.mp hx).2
    obtain ⟨op, r⟩ := x; cases r <;> cases op <;> simp_all [Entry.queuedPrebuilt, Entry.isBarrier]
  have hd : ∀ x ∈ s.queue.filter Entry.queuedDispatch, x.isBarrier = false := by
    intro x hx; have := (List.mem_filter.mp hx).2
    obtain ⟨op, r⟩ := x; cases r <;> cases op <;> simp_all [Entry.queuedDispatch, Entry.isBarrier]
  have hc : ∀ x ∈ s.queue.filter Entry.queuedCustom, x.isBarrier = false := by
    intro x hx; have := (List.mem_filter.mp hx).2
    obtain ⟨op, r⟩ := x; cases r <;> cases op <;> simp_all [Entry.queuedCustom, Entry.isBarrier]
  have none_of : ∀ l : List (Entry Unit), (∀ x ∈ l, x.isBarrier = false) → (l.filter Entry.isBarrier).length = 0 := by
    intro l hl; simp only [List.length_eq_zero_iff, List.filter_eq_nil_iff]; intro x hx; simp [hl x hx]
  have hm : ((mergedBarrier s.queue).filter Entry.isBarrier).length ≤ 1 := by
    unfold mergedBarrier; dsimp only; split <;> simp [List.filter_cons, Entry.isBarrier]
  simp only [h1, List.nil_append, List.filter_append, List.length_append, none_of _ hk, none_of _ hp, none_of _ hd,
    none_of _ hc]
  simp [List.filter_cons, Entry.isBarrier]
  omega

theorem idle_replaceWith (s : State Unit) (op : Op Unit) (h : Idle s.queue) : Idle (s.replaceWith op).queue := by
  have := wf_replaceWith s op (idle_queueWF h)
  unfold State.replaceWith
  rw [filter_running_of_idle h, List.nil_append]
  exact idle_replaced_tail s.queue op

theorem fetch_mem_replaceWith (s : State Unit) (ev : Array Unit) :
    (⟨.fetchDifference ev, none⟩ : Entry Unit) ∈ (s.replaceWith (.fetchDifference ev)).queue := by
  unfold State.replaceWith; simp

/-- The head of a replace of an idle queue: a queued batch, or the new op. -/
theorem replaceWith_head (s : State Unit) (ev : Array Unit) (h : Idle s.queue) {x : Entry Unit}
    {rest : List (Entry Unit)} (hq : (s.replaceWith (.fetchDifference ev)).queue = x :: rest) :
    x.op = .fetchDifference ev ∨ ∃ gs src, x.op = .processBatch gs src := by
  unfold State.replaceWith at hq
  rw [filter_running_of_idle h, List.nil_append] at hq
  cases hk : s.queue.filter Entry.keptQueued with
  | nil => rw [hk] at hq; simp at hq; exact .inl (by rw [← hq.1])
  | cons y ys =>
    rw [hk] at hq
    simp only [List.cons_append, List.append_assoc, List.cons.injEq] at hq
    have hxk : x ∈ s.queue.filter Entry.keptQueued := by rw [hk, ← hq.1]; exact List.mem_cons_self ..
    have : x.keptQueued = true := (List.mem_filter.mp hxk).2
    obtain ⟨op, r⟩ := x; cases r <;> cases op <;> simp_all [Entry.keptQueued]

/-! ### A row that pops the head and starts the next -/

/-- What the old queue covered, with the old inbox. -/
def QC (I : List (Input Unit)) (c : State Unit) (e : LogEntry) : Prop := ∃ x ∈ c.queue, EntryCovers I c x e

/-- A row whose state before `start` is idle: `start_ok`, its cover composed with the row's own. -/
theorem idle_start_ok {w' W : World} {I : List (Input Unit)} {c s : State Unit}
    (hidle : Idle s.queue) (hbar : (s.queue.filter Entry.isBarrier).length ≤ 1) (hnoItems : w'.items = [])
    (hproj : ∀ p, s.stored = some p → p.pts ≤ w'.store.pts)
    (hpoll : s.stored = none → ∀ x rest, s.queue = x :: rest → ∃ ev, x.op = .fetchDifference ev)
    (hqd : s.stored = none → s.queue ≠ []) (hnone : w'.store.state = none → s.stored = none)
    {E₀ : List (Effect Unit)} (h₀ : Inert E₀) (A : After w' W (E₀ ++ s.start.effects.toList))
    (hcov : ∀ e, w'.store.pts < e.pts → QC I c e → ∃ y ∈ s.queue, EntryCovers w'.inbox s y e) :
    LCore W s.start.state ∧ ∀ e, w'.store.pts < e.pts → QC I c e → QC W.inbox s.start.state e := by
  have P : StartPre w' s := ⟨fun x hx => hidle x (List.mem_of_mem_drop hx),
    fun x rest hq => hidle x (by rw [hq]; exact List.mem_cons_self ..), hbar, hnoItems, hproj, hpoll, hqd, hnone⟩
  obtain ⟨lc, cm⟩ := start_ok P h₀ A
  refine ⟨lc, fun e hlt hq => ?_⟩
  obtain ⟨y, hy, hcy⟩ := hcov e hlt hq
  exact cm e hlt y hy hcy

theorem inert_nil : Inert ([] : List (Effect Unit)) := ⟨rfl, fun _ _ h => (by cases h), fun _ _ h => (by cases h)⟩

theorem inert_status (st : SyncStatus) : Inert [Effect.status st] := by
  refine ⟨rfl, fun _ _ h => ?_, fun _ _ h => ?_⟩ <;> simp at h

/-- The running head, as the queue's first entry. -/
theorem head_of_running {c : State Unit} {ρ : Running Unit} (h : c.running? = some ρ) :
    ∃ op rest, c.queue = ⟨op, some ρ⟩ :: rest := by
  unfold State.running? at h
  cases hq : c.queue with
  | nil => rw [hq] at h; cases h
  | cons x rest =>
    rw [hq] at h
    obtain ⟨op, r⟩ := x
    simp only [List.head?_cons, Option.bind_some] at h
    subst h; exact ⟨op, rest, rfl⟩

theorem noReset_of {c : State Unit} {ρ : Running Unit} (h : c.running? = some ρ) (hρ : ρ.cls ≠ .timer)
    (hρ' : ρ.cls ≠ .reset) : NoResetRunning c := by
  intro t P
  refine ⟨fun h' => ?_, fun h' => ?_, fun b st f h' => ?_⟩ <;> rw [h] at h' <;> cases h' <;>
    simp [Running.cls] at hρ hρ'

/-- A core whose head is past its poll's initial state has a projection. -/
theorem stored_of_basis {w : World} {c : State Unit} (lc : LCore w c) {op : Op Unit} {r : Option (Running Unit)}
    {rest : List (Entry Unit)} (hq : c.queue = ⟨op, r⟩ :: rest) (hr : ¬ NoBasis r) : ∃ b, c.stored = some b := by
  cases hs : c.stored with
  | some b => exact ⟨b, rfl⟩
  | none => obtain ⟨ev, _, h⟩ := lc.storedPoll hs _ _ hq; exact absurd h hr

/-- A core whose head is not a poll has a projection. -/
theorem stored_of_head {w : World} {c : State Unit} (lc : LCore w c) {op : Op Unit} {r : Option (Running Unit)}
    {rest : List (Entry Unit)} (hq : c.queue = ⟨op, r⟩ :: rest) (hop : ∀ ev, op ≠ .fetchDifference ev) :
    ∃ b, c.stored = some b := by
  cases hs : c.stored with
  | some b => exact ⟨b, rfl⟩
  | none => obtain ⟨ev, h, _⟩ := lc.storedPoll hs _ _ hq; exact absurd h (hop ev)

/-- A head that has asked from a state means the core has a projection, so the store has a state. -/
theorem noStore_false {w : World} {c : State Unit} (lc : LCore w c) {op : Op Unit} {r : Option (Running Unit)}
    {rest : List (Entry Unit)} (hq : c.queue = ⟨op, r⟩ :: rest) (hr : ¬ NoBasis r) : w.store.state = none → False :=
  fun h => by
    obtain ⟨b, hb⟩ := stored_of_basis lc hq hr
    have := lc.projNone h
    rw [hb] at this; cases this

theorem pop_queue {c : State Unit} {x : Entry Unit} {rest : List (Entry Unit)} (hq : c.queue = x :: rest) :
    c.pop.queue = rest := by simp [State.pop, State.rest, hq]

/-- The tail of a well-formed queue covers as it did, wherever it goes. -/
theorem tail_covers {c : State Unit} (hwf : WF c) {x : Entry Unit} {rest : List (Entry Unit)} (hq : c.queue = x :: rest)
    {y : Entry Unit} (hy : y ∈ rest) {I I' : List (Input Unit)} {c' : State Unit} {e : LogEntry}
    (h : EntryCovers I c y e) : EntryCovers I' c' y e := by
  have hidle : Idle rest := by unfold WF QueueWF at hwf; rw [hq] at hwf; exact hwf
  exact entryCovers_idle' (hidle y hy) h

theorem barrierCount_pop {c : State Unit} {x : Entry Unit} {rest : List (Entry Unit)} (hq : c.queue = x :: rest)
    (hb : (c.queue.filter Entry.isBarrier).length ≤ 1) : (rest.filter Entry.isBarrier).length ≤ 1 := by
  have := barrierCount_tail c.queue; rw [hq] at this hb; simp only [List.drop_one, List.tail_cons] at this; omega

/-- A custom operation done: its entry leaves, the next starts. -/
theorem row_customDone {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {t : Token} (hrun : c.running? = some (.custom t))
    (A : After w' W c.onCustomDone.effects.toList) :
    LCore W c.onCustomDone.state ∧ ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox c.onCustomDone.state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  obtain ⟨id, rfl⟩ : ∃ id, op = .custom id := by cases op <;> simp [Entry.valid] at hv ⊢
  have heq : c.onCustomDone = c.pop.start := by unfold State.onCustomDone; rw [hq]
  rw [heq] at A ⊢
  obtain ⟨b, hb⟩ := stored_of_head lc hq (fun ev h => by cases h)
  refine idle_start_ok (hnone := fun h => lc.projNone (by rw [← hst]; exact h)) (by rw [pop_queue hq]; exact (by unfold WF QueueWF at hwf; rw [hq] at hwf; exact hwf))
    (by rw [pop_queue hq]; exact barrierCount_pop hq lc.barriers) hnoItems
    (fun p hp => hst ▸ lc.projLe p hp (noReset_of hrun (by simp [Running.cls]) (by simp [Running.cls])))
    (fun hn => by simp [State.pop, hb] at hn) (fun hn => by simp [State.pop, hb] at hn) inert_nil (by simpa using A) ?_
  intro e _ ⟨x, hx, hcov⟩
  rw [hq] at hx
  rcases List.mem_cons.mp hx with rfl | hx
  · simp [EntryCovers] at hcov
  · exact ⟨x, by rw [pop_queue hq]; exact hx, tail_covers hwf hq hx hcov⟩

/-- A row that pops the running head `x0` and starts an idle state `s` holding the rest (or a poll): what `x0`
covered, `hx0` says `s` covers. -/
theorem pop_start_row {w w' W : World} {c s : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {x0 : Entry Unit} {rest : List (Entry Unit)} (hq : c.queue = x0 :: rest)
    (hidle : Idle s.queue) (hbar : (s.queue.filter Entry.isBarrier).length ≤ 1)
    (hproj : ∀ p, s.stored = some p → p.pts ≤ w.store.pts) (hpoll : s.stored = none → False)
    (hrest : ∀ y ∈ rest, (∀ e, ¬ EntryCovers w.inbox c y e) ∨ y ∈ s.queue)
    (hx0 : ∀ e, w.store.pts < e.pts → EntryCovers w.inbox c x0 e → ∃ y ∈ s.queue, EntryCovers w'.inbox s y e)
    {E₀ : List (Effect Unit)} (h₀ : Inert E₀) (A : After w' W (E₀ ++ s.start.effects.toList))
    (hnone : w.store.state = none → False) :
    LCore W s.start.state ∧ ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox s.start.state e := by
  refine idle_start_ok hidle hbar hnoItems (fun p hp => hst ▸ hproj p hp) (fun hn => (hpoll hn).elim)
    (fun hn => (hpoll hn).elim) (fun h => (hnone (hst ▸ h)).elim) h₀ A ?_
  intro e hlt ⟨x, hx, hcov⟩
  rw [hq] at hx
  rcases List.mem_cons.mp hx with rfl | hx
  · exact hx0 e (hst ▸ hlt) hcov
  · rcases hrest x hx with h | h
    · exact absurd hcov (h e)
    · exact ⟨x, h, tail_covers hwf hq hx hcov⟩

theorem idle_rest {c : State Unit} (hwf : WF c) {x : Entry Unit} {rest : List (Entry Unit)} (hq : c.queue = x :: rest) :
    Idle rest := by unfold WF QueueWF at hwf; rw [hq] at hwf; exact hwf

theorem isBarrier_withIncoming (inc : Array Unit) (e : Entry Unit) : (e.withIncoming inc).isBarrier = e.isBarrier := by
  obtain ⟨op, r⟩ := e; cases op <;> rfl

/-- A delivery done: its entry leaves, the queued barriers take the incoming ids, the next starts. -/
theorem row_dispatched {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {t : Token} (hrun : c.running? = some (.dispatch t)) (inc : Option Unit)
    (A : After w' W (c.onDispatched inc).effects.toList) :
    LCore W (c.onDispatched inc).state ∧
      ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.onDispatched inc).state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  obtain ⟨ev, rfl⟩ : ∃ ev, op = .dispatchEvents ev := by cases op <;> simp [Entry.valid] at hv ⊢
  have heq : c.onDispatched inc =
      ({ c.pop with queue := rest.map (Entry.withIncoming inc.toArray) } : State Unit).start := by
    unfold State.onDispatched; rw [hq]; simp [pop_queue hq]
  rw [heq] at A ⊢
  obtain ⟨b, hb⟩ := stored_of_head lc hq (fun ev h => by cases h)
  have hidle := idle_rest hwf hq
  refine idle_start_ok (hnone := fun h => lc.projNone (by rw [← hst]; exact h)) (fun y hy => ?_) ?_ hnoItems
    (fun p hp => hst ▸ lc.projLe p hp (noReset_of hrun (by simp [Running.cls]) (by simp [Running.cls])))
    (fun hn => by simp [State.pop, hb] at hn) (fun hn => by simp [State.pop, hb] at hn) inert_nil (by simpa using A) ?_
  · obtain ⟨z, hz, rfl⟩ := List.mem_map.mp hy
    rw [withIncoming_running]; exact hidle z hz
  · have hb' := barrierCount_pop hq lc.barriers
    show ((rest.map (Entry.withIncoming inc.toArray)).filter Entry.isBarrier).length ≤ 1
    rw [List.filter_map, List.length_map]
    have : (Entry.isBarrier ∘ Entry.withIncoming inc.toArray) = Entry.isBarrier := by
      funext e; exact isBarrier_withIncoming _ e
    rw [this]; exact hb'
  · intro e _ ⟨x, hx, hcov⟩
    rw [hq] at hx
    rcases List.mem_cons.mp hx with rfl | hx
    · simp [EntryCovers] at hcov
    · refine ⟨x.withIncoming inc.toArray, List.mem_map_of_mem hx, ?_⟩
      have hxi := hidle x hx
      obtain ⟨xop, xr⟩ := x
      simp only at hxi; subst hxi
      cases xop <;> simp only [Entry.withIncoming, EntryCovers] at hcov ⊢ <;> exact hcov

/-- The barrier's probe answered: alone, it passes and the queue empties; else it steps aside and the next starts. -/
theorem row_probed {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {t : Token} (hrun : c.running? = some (.probe t))
    (A : After w' W c.onProbed.effects.toList) :
    LCore W c.onProbed.state ∧ ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox c.onProbed.state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  obtain ⟨subs, inc, rfl⟩ : ∃ subs inc, op = .stateBarrier subs inc := by cases op <;> simp [Entry.valid] at hv ⊢
  obtain ⟨b, hb⟩ := stored_of_head lc hq (fun ev h => by cases h)
  have hnr := noReset_of hrun (by simp [Running.cls]) (by simp [Running.cls])
  have hidle := idle_rest hwf hq
  have hrestBar : (rest.filter Entry.isBarrier).length = 0 := by
    have := lc.barriers; rw [hq, List.filter_cons_of_pos (by rfl)] at this; simp only [List.length_cons] at this; omega
  have headNone : ∀ e, ¬ EntryCovers w.inbox c ⟨.stateBarrier subs inc, some (.probe t)⟩ e := by
    intro e h; simp [EntryCovers] at h
  cases rest with
  | nil =>
    have heq : c.onProbed = { state := c.pop, effects := #[.barrierPassed subs.toArray inc] } := by
      unfold State.onProbed; rw [hq]; rfl
    rw [heq] at A ⊢
    have hitems : W.items = [] := by
      rw [items_after hnoItems A.effects A.requests A.inbox A.timers A.resets A.answers A.firsts A.firstAnswers]; rfl
    refine ⟨lcore_empty (hnone := fun h => lc.projNone (by rw [← hst, ← A.store]; exact h)) (pop_queue hq) hitems (fun p hp => A.store ▸ hst ▸ lc.projLe p hp hnr) ⟨b, hb⟩, ?_⟩
    intro e _ ⟨x, hx, hcov⟩
    rw [hq] at hx; simp only [List.mem_singleton] at hx; subst hx; exact absurd hcov (headNone e)
  | cons y rest' =>
    have heq : c.onProbed = (c.pop.append (.stateBarrier subs inc)).start := by
      unfold State.onProbed; rw [hq]; rfl
    rw [heq] at A ⊢
    have hsq : (c.pop.append (.stateBarrier subs inc)).queue = y :: rest' ++ [⟨.stateBarrier subs inc, none⟩] := by
      simp [State.append, pop_queue hq]
    refine pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq (by rw [hsq]; exact idle_append hidle rfl) ?_
      (fun p hp => lc.projLe p hp hnr) (fun hn => by simp [State.append, State.pop, hb] at hn)
      (fun z hz => .inr (by rw [hsq]; exact List.mem_append_left _ hz)) (fun e _ h => absurd h (headNone e))
      inert_nil (by simpa using A)
    rw [hsq, List.filter_append, List.length_append, hrestBar]; simp [List.filter_cons, Entry.isBarrier]

theorem finish_andThen (s : State Unit) (ev : Array Unit) :
    (s.finish ev).andThen State.start =
      { state := ({ s.insertEvents ev with status := .idle } : State Unit).start.state,
        effects := #[.status .idle] ++ ({ s.insertEvents ev with status := .idle } : State Unit).start.effects } := rfl

/-- The chain's end answered: the cycle ends (its events queued) or waits for the coordinator; the next starts. -/
theorem row_chainEnded {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {t : Token} {evs : Array Unit} (hrun : c.running? = some (.endChain t evs))
    (taken : Bool) (A : After w' W (c.onChainEnded taken).effects.toList) :
    LCore W (c.onChainEnded taken).state ∧
      ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.onChainEnded taken).state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
  have hnr := noReset_of hrun (by simp [Running.cls]) (by simp [Running.cls])
  have hidle := idle_rest hwf hq
  have headNone : ∀ e, ¬ EntryCovers w.inbox c ⟨.fetchDifference ev0, some (.endChain t evs)⟩ e := by
    intro e h; simp [EntryCovers] at h
  have hbar := barrierCount_pop hq lc.barriers
  have hproj : ∀ p, c.stored = some p → p.pts ≤ w.store.pts := fun p hp => lc.projLe p hp hnr
  obtain ⟨b, hb⟩ := stored_of_basis lc hq (by simp [NoBasis])
  -- the cycle ends: its events go in, the status goes idle, the next starts
  have finishRow : ∀ (s0 : State Unit) (ev : Array Unit), s0.queue = rest → s0.stored = c.stored →
      After w' W ((s0.finish ev).andThen State.start).effects.toList →
      LCore W ((s0.finish ev).andThen State.start).state ∧
        ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox ((s0.finish ev).andThen State.start).state e := by
    intro s0 ev hs0 hs0st A'
    rw [finish_andThen] at A' ⊢
    obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue s0 ev
    rw [hs0] at hmem hcnt
    refine pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq (idle_insertEvents s0 ev (hs0 ▸ hidle)) (by simp only; omega)
      (fun p hp => hproj p (by simpa [hsst, hs0st] using hp)) ?_ (fun z hz => .inr (hmem z hz))
      (fun e _ h => absurd h (headNone e)) (inert_status .idle) (by simpa using A')
    intro hn; simp only [hsst, hs0st, hb] at hn; cases hn
  have hpq : c.pop.queue = rest := pop_queue hq
  cases taken with
  | false =>
    have heq : c.onChainEnded false = (c.pop.finish evs).andThen State.start := by unfold State.onChainEnded; rw [hq]; rfl
    rw [heq] at A ⊢
    exact finishRow c.pop evs hpq rfl A
  | true =>
    cases hcr : c.channelResets with
    | endedEarly ended =>
      have heq : c.onChainEnded true =
          (({ c.pop with channelResets := .none } : State Unit).finish (evs ++ ended.toArray)).andThen State.start := by
        unfold State.onChainEnded; rw [hq]; simp [State.pop, hcr]
      rw [heq] at A ⊢
      exact finishRow _ (evs ++ ended.toArray) hpq rfl A
    | none =>
      -- the chain's events go in now; the cycle ends when the context does
      have heq : c.onChainEnded true = (({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs).start := by
        unfold State.onChainEnded; rw [hq]; simp [State.pop, hcr]
      rw [heq] at A ⊢
      obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have hqe : ({ c.pop with channelResets := .awaiting } : State Unit).queue = rest := by simp [hpq]
      rw [hqe] at hmem
      refine pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq
        (idle_insertEvents _ evs (by simpa [hpq] using hidle)) (by rw [hcnt]; simpa [hpq] using hbar)
        (fun p hp => hproj p (by rw [hsst] at hp; simpa [State.pop] using hp))
        (fun hn => by rw [hsst] at hn; simp [State.pop, hb] at hn)
        (fun z hz => .inr (hmem z hz)) (fun e _ h => absurd h (headNone e)) inert_nil (by simpa using A)
    | awaiting =>
      -- the chain's events go in now; the cycle ends when the context does
      have heq : c.onChainEnded true = (({ c.pop with channelResets := .awaiting } : State Unit).insertEvents evs).start := by
        unfold State.onChainEnded; rw [hq]; simp [State.pop, hcr]
      rw [heq] at A ⊢
      obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue ({ c.pop with channelResets := .awaiting } : State Unit) evs
      have hqe : ({ c.pop with channelResets := .awaiting } : State Unit).queue = rest := by simp [hpq]
      rw [hqe] at hmem
      refine pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq
        (idle_insertEvents _ evs (by simpa [hpq] using hidle)) (by rw [hcnt]; simpa [hpq] using hbar)
        (fun p hp => hproj p (by rw [hsst] at hp; simpa [State.pop] using hp))
        (fun hn => by rw [hsst] at hn; simp [State.pop, hb] at hn)
        (fun z hz => .inr (hmem z hz)) (fun e _ h => absurd h (headNone e)) inert_nil (by simpa using A)

/-! ### Rows that keep the head and change what it runs -/

theorem noReset_of' {c : State Unit} {ρ : Running Unit} (h : c.running? = some ρ)
    (hρ : ∀ t P, ρ ≠ .resetWait t P ∧ ρ ≠ .reset t P ∧ ∀ b st f, ρ ≠ .firstLaunchCommit t b st f) :
    NoResetRunning c := by
  intro t P; rw [h]
  exact ⟨fun h' => (hρ t P).1 (Option.some.inj h'), fun h' => (hρ t P).2.1 (Option.some.inj h'),
    fun b st f h' => (hρ t P).2.2 b st f (Option.some.inj h')⟩

theorem no_answer_of_items_nil {W : World} (h : W.items = []) (t : Token) (a : Answer Unit) :
    Input.answered t a ∉ W.inbox := by
  intro hm
  have := (items_nil_parts h).2.2.1
  rw [List.filterMap_eq_nil_iff] at this
  have h' := this _ hm; simp [Input.item?] at h'

theorem no_committed_of_items_nil {W : World} (h : W.items = []) (t : Token) (r : CommitResult Unit) :
    Input.committed t r ∉ W.inbox := not_committed_of_items_nil h t r

/-- A row that leaves the head's op and runs `r` on it, emitting `eff` (`effectForHead` on `c'`, `c` with another
projection or reset count): `newHead_ok`, and the tail covers as it did. -/
theorem effectForHead_row {w w' W : World} {c c' : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {op : Op Unit} {ρ : Running Unit} {rest : List (Entry Unit)}
    (hq : c.queue = ⟨op, some ρ⟩ :: rest) (hq' : c'.queue = c.queue) (r : Running Unit) (eff : Effect Unit)
    (A : After w' W (c'.effectForHead r eff).effects.toList) (hvalid : (⟨op, some r⟩ : Entry Unit).valid)
    (hitem : eff.item? = some (r.token, r.cls))
    (hplan : ∀ t p, eff = .commit t p → ∃ after, r = .commit t after ∧ PlanMatches p after)
    (hpre : ∀ t f, eff = .replayPrebuilt t f → r = .commit t .prebuilt)
    (hproj : ∀ p, c'.stored = some p → NoResetRunning (c'.effectForHead r eff).state → p.pts ≤ w.store.pts)
    (hbasis : ∀ t b l f, (r = .request t (.getDifference b l) f ∨ r = .retry t (.getDifference b l) f) →
      b.pts ≤ w.store.pts)
    (hpoll : c'.stored = none → ∃ ev, op = .fetchDifference ev ∧ NoBasis (some r))
    (hx0 : ∀ e, w.store.pts < e.pts → EntryCovers w.inbox c ⟨op, some ρ⟩ e →
      EntryCovers W.inbox (c'.effectForHead r eff).state ⟨op, some r⟩ e)
    (hnone : w.store.state = none → c'.stored = none) :
    LCore W (c'.effectForHead r eff).state ∧
      ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c'.effectForHead r eff).state e := by
  have hq'' : (c'.effectForHead r eff).state.queue = ⟨op, some r⟩ :: rest := by
    simp [State.effectForHead, State.runHead, State.bump, hq', hq]
  have hidle := idle_rest hwf hq
  have hbar : (((⟨op, some r⟩ : Entry Unit) :: rest).filter Entry.isBarrier).length ≤ 1 := by
    rw [filter_barrier_head (r := some ρ), ← hq]; exact lc.barriers
  have hstored : (c'.effectForHead r eff).state.stored = c'.stored := by
    simp only [State.effectForHead, State.bump]; unfold State.runHead; split <;> rfl
  refine ⟨newHead_ok hq'' hidle hvalid (by rw [hq'']; exact hbar) hnoItems A.effects A.requests A.inbox A.timers
    A.resets A.answers A.firsts A.firstAnswers A.store (by simp [State.effectForHead, hitem]) ?_ ?_
    (fun p hp hn => hst ▸ hproj p (hstored ▸ hp) hn) (fun t b l f h => hst ▸ hbasis t b l f h)
    (fun hn => hpoll (hstored ▸ hn)) (fun h => by rw [hstored]; exact hnone (hst ▸ h)), ?_⟩
  · intro t p hm; simp only [State.effectForHead, List.mem_singleton, Array.toList] at hm
    exact hplan t p (by simpa using hm.symm)
  · intro t f hm; simp only [State.effectForHead, List.mem_singleton, Array.toList] at hm
    exact hpre t f (by simpa using hm.symm)
  · intro e hlt ⟨x, hx, hcov⟩
    rw [hq] at hx
    rcases List.mem_cons.mp hx with rfl | hx
    · exact ⟨_, by rw [hq'']; exact List.mem_cons_self .., hx0 e (hst ▸ hlt) hcov⟩
    · exact ⟨x, by rw [hq'']; exact List.mem_cons_of_mem _ hx, tail_covers hwf hq hx hcov⟩

/-- A row that replaces an idle queue with a poll (`replaceWith`, the restart arm): the poll covers every entry. -/
theorem poll_row {w' W : World} {I : List (Input Unit)} {c s0 : State Unit} (hidle : Idle s0.queue)
    (hnoItems : w'.items = []) (hproj : ∀ p, s0.stored = some p → p.pts ≤ w'.store.pts) (hsome : ∃ b, s0.stored = some b)
    (ev : Array Unit) {E₀ : List (Effect Unit)} (h₀ : Inert E₀)
    (A : After w' W (E₀ ++ (s0.replaceWith (.fetchDifference ev)).start.effects.toList))
    (hnone : w'.store.state = none → False) :
    LCore W (s0.replaceWith (.fetchDifference ev)).start.state ∧
      ∀ e, w'.store.pts < e.pts → QC I c e → QC W.inbox (s0.replaceWith (.fetchDifference ev)).start.state e := by
  obtain ⟨b, hb⟩ := hsome
  exact idle_start_ok (idle_replaceWith s0 _ hidle) (barrierCount_replaceWith s0 ev hidle) hnoItems hproj
    (fun hn => by simp [State.replaceWith, hb] at hn) (fun hn => by simp [State.replaceWith, hb] at hn)
    (fun h => (hnone h).elim) h₀ A
    (fun e _ _ => ⟨_, fetch_mem_replaceWith s0 ev, trivial⟩)

theorem restart_eq (s : State Unit) (ev : Array Unit) :
    s.restart ev = ((s.insertEvents ev).replaceWith (.fetchDifference #[])).start := rfl

/-- The restart arm from an idle state with a projection. -/
theorem restart_row {w' W : World} {I : List (Input Unit)} {c s0 : State Unit} (hidle : Idle s0.queue)
    (hnoItems : w'.items = []) (hproj : ∀ p, s0.stored = some p → p.pts ≤ w'.store.pts) (hsome : ∃ b, s0.stored = some b)
    (ev : Array Unit) (A : After w' W (s0.restart ev).effects.toList) (hnone : w'.store.state = none → False) :
    LCore W (s0.restart ev).state ∧ ∀ e, w'.store.pts < e.pts → QC I c e → QC W.inbox (s0.restart ev).state e := by
  rw [restart_eq] at A ⊢
  have hst := (insertEvents_queue s0 ev).2.2
  exact poll_row (idle_insertEvents s0 ev hidle) hnoItems (fun p hp => hproj p (hst ▸ hp))
    (by rw [hst]; exact hsome) #[] inert_nil (by simpa using A) hnone

/-! ### The rows of the inputs that answer the head -/

theorem pushFront_pop_queue {c : State Unit} {x : Entry Unit} {rest : List (Entry Unit)} (hq : c.queue = x :: rest)
    (op : Op Unit) : (c.pop.pushFront op).queue = ⟨op, none⟩ :: rest := by
  simp [State.pushFront, pop_queue hq]

theorem barrierCount_front {op : Op Unit} (hop : ∀ subs inc, op ≠ .stateBarrier subs inc) (rest : List (Entry Unit))
    (h : (rest.filter Entry.isBarrier).length ≤ 1) :
    (((⟨op, none⟩ : Entry Unit) :: rest).filter Entry.isBarrier).length ≤ 1 := by
  rw [barrierCount_cons _ _ (by cases op <;> simp_all [Entry.isBarrier])]; exact h

/-- The reset ended: the chain goes on with a poll at the head, from the store's state. -/
theorem row_resetDone {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {t : Token} {P : Nat} (hrun : c.running? = some (.reset t P))
    {st : Option AccountState} (hin : ∀ p, st = some p → 1 ≤ p.pts ∧ p.pts ≤ w.store.pts)
    (A : After w' W (c.onResetDone st).effects.toList) :
    LCore W (c.onResetDone st).state ∧
      ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.onResetDone st).state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have heq : c.onResetDone st =
      (({ c.pop with stored := st } : State Unit).pushFront (.fetchDifference c.headEvents)).start := by
    unfold State.onResetDone; rw [hq]
  rw [heq] at A ⊢
  have hsq : (({ c.pop with stored := st } : State Unit).pushFront (.fetchDifference c.headEvents)).queue =
      ⟨.fetchDifference c.headEvents, none⟩ :: rest := by simp [State.pushFront, pop_queue hq]
  have hcov0 : ∀ e, w'.store.pts < e.pts → QC w.inbox c e →
      ∃ y ∈ (({ c.pop with stored := st } : State Unit).pushFront (.fetchDifference c.headEvents)).queue,
        EntryCovers w'.inbox (({ c.pop with stored := st } : State Unit).pushFront (.fetchDifference c.headEvents)) y e :=
    fun e _ _ => ⟨⟨.fetchDifference c.headEvents, none⟩, by rw [hsq]; exact List.mem_cons_self .., trivial⟩
  cases st with
  | some p =>
    exact pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq
      (by rw [hsq]; exact idle_cons rfl (idle_rest hwf hq))
      (by rw [hsq]; exact barrierCount_front (fun _ _ h => by cases h) _ (barrierCount_pop hq lc.barriers))
      (fun p' hp' => by simp [State.pushFront] at hp'; subst hp'; exact (hin _ rfl).2)
      (fun hn => by simp [State.pushFront] at hn)
      (fun z hz => .inr (by rw [hsq]; exact List.mem_cons_of_mem _ hz))
      (fun e _ _ => ⟨⟨.fetchDifference c.headEvents, none⟩, by rw [hsq]; exact List.mem_cons_self .., trivial⟩) inert_nil
      (by simpa using A)
  | none =>
    -- nothing was written: the poll reads the store again
    exact idle_start_ok (hnone := fun _ => rfl) (by rw [hsq]; exact idle_cons rfl (idle_rest hwf hq))
      (by rw [hsq]; exact barrierCount_front (fun _ _ h => by cases h) _ (barrierCount_pop hq lc.barriers)) hnoItems
      (fun p' hp' => by simp [State.pushFront] at hp')
      (fun _ x rest' h => by rw [hsq] at h; cases h; exact ⟨_, rfl⟩) (fun _ => by rw [hsq]; simp) inert_nil
      (by simpa using A) hcov0

/-- A first launch's commit ended (M8a): with a state stored, the chain goes on with a poll from it; with none (it
wrote nothing), the batch again after the backoff. -/
theorem row_firstLaunchDone {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {t b0 : Token} {st0 : AccountState} {f : Nat}
    (hrun : c.running? = some (.firstLaunchCommit t b0 st0 f))
    {st : Option AccountState} (hin : ∀ p, st = some p → 1 ≤ p.pts ∧ p.pts ≤ w.store.pts)
    (A : After w' W (c.onResetDone st).effects.toList) :
    LCore W (c.onResetDone st).state ∧
      ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.onResetDone st).state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
  have heq0 : c.onResetDone st = c.onFirstLaunchCommitDone st f := by unfold State.onResetDone; rw [hq]
  rw [heq0] at A ⊢
  cases st with
  | some p =>
    have heq : c.onFirstLaunchCommitDone (some p) f =
        (({ c.pop with stored := some p, resets := 0 } : State Unit).pushFront (.fetchDifference c.headEvents)).start :=
      rfl
    rw [heq] at A ⊢
    have hsq : (({ c.pop with stored := some p, resets := 0 } : State Unit).pushFront
        (.fetchDifference c.headEvents)).queue = ⟨.fetchDifference c.headEvents, none⟩ :: rest := by
      simp [State.pushFront, pop_queue hq]
    have hp := hin p rfl
    exact pop_start_row (hnone := fun h => by rw [pts_of_none h] at hp; omega) lc hwf hst hnoItems hq
      (by rw [hsq]; exact idle_cons rfl (idle_rest hwf hq))
      (by rw [hsq]; exact barrierCount_front (fun _ _ h => by cases h) _ (barrierCount_pop hq lc.barriers))
      (fun p' hp' => by simp [State.pushFront] at hp'; subst hp'; exact hp.2)
      (fun hn => by simp [State.pushFront] at hn)
      (fun z hz => .inr (by rw [hsq]; exact List.mem_cons_of_mem _ hz))
      (fun e _ _ => ⟨⟨.fetchDifference c.headEvents, none⟩, by rw [hsq]; exact List.mem_cons_self .., trivial⟩) inert_nil
      (by simpa using A)
  | none =>
    have heq : c.onFirstLaunchCommitDone none f =
        ({ c with stored := none } : State Unit).effectForHead (.retry c.token .firstLaunchBatch (f + 1))
          (.startTimer c.token (retryDelay (f + 1))) := rfl
    rw [heq] at A ⊢
    exact effectForHead_row (c' := { c with stored := none }) lc hwf hst hnoItems hq rfl _ _ A trivial rfl
      (fun _ _ h => by cases h) (fun _ _ h => by cases h) (fun p' hp' _ => by cases hp')
      (fun _ _ _ _ h => by rcases h with h | h <;> cases h) (fun _ => ⟨ev0, rfl, trivial⟩) (fun _ _ _ => trivial)
      (fun _ => rfl)

/-- A timer fired: a batch's wait ends in its processing, a gap wait in a poll, a retry's backoff in the request, a
reset's wait in the reset. -/
theorem row_timer {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {ρ : Running Unit} (hrun : c.running? = some ρ) (hcls : ρ.cls = .timer)
    (A : After w' W c.onTimer.effects.toList) :
    LCore W c.onTimer.state ∧ ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox c.onTimer.state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  have hidle := idle_rest hwf hq
  cases ρ with
  | timer t =>
    have hnr := noReset_of' hrun (fun _ _ => ⟨by simp, by simp, fun _ _ _ => by simp⟩)
    cases op with
    | batchUpdates gs src =>
      obtain ⟨b, hb⟩ := stored_of_head lc hq (fun ev h => by cases h)
      have heq : c.onTimer = (c.pop.pushFront (.processBatch gs src)).start := by unfold State.onTimer; rw [hq]
      rw [heq] at A ⊢
      have hsq := pushFront_pop_queue hq (.processBatch gs src)
      exact pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq (by rw [hsq]; exact idle_cons rfl hidle)
        (by rw [hsq]; exact barrierCount_front (fun _ _ h => by cases h) _ (barrierCount_pop hq lc.barriers))
        (fun p hp => lc.projLe p hp hnr) (fun hn => by simp [State.pushFront, State.pop, hb] at hn)
        (fun z hz => .inr (by rw [hsq]; exact List.mem_cons_of_mem _ hz))
        (fun e _ h => ⟨_, by rw [hsq]; exact List.mem_cons_self .., by simpa [EntryCovers] using h⟩) inert_nil
        (by simpa using A)
    | gapWait =>
      obtain ⟨b, hb⟩ := stored_of_head lc hq (fun ev h => by cases h)
      have heq : c.onTimer = (c.pop.replaceWith (.fetchDifference #[])).start := by unfold State.onTimer; rw [hq]
      rw [heq] at A ⊢
      exact poll_row (hnone := fun h => noStore_false lc hq (by simp [NoBasis]) (by rw [← hst]; exact h)) (s0 := c.pop) (by rw [pop_queue hq]; exact hidle) hnoItems (fun p hp => hst ▸ lc.projLe p hp hnr)
        ⟨b, hb⟩ #[] inert_nil (by simpa using A)
    | _ => simp [Entry.valid] at hv
  | retry t r f =>
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    have hnr := noReset_of' hrun (fun _ _ => ⟨by simp, by simp, fun _ _ _ => by simp⟩)
    have heq : c.onTimer = c.effectForHead (.request c.token r f) (.send c.token r) := by
      unfold State.onTimer; rw [hq]; rfl
    rw [heq] at A ⊢
    refine effectForHead_row (hnone := lc.projNone) lc hwf hst hnoItems hq rfl _ _ A trivial rfl (fun _ _ h => by cases h)
      (fun _ _ h => by cases h) (fun p hp _ => lc.projLe p hp hnr) ?_ ?_ ?_
    · intro t' b l f' h
      rcases h with h | h <;> cases h
      exact lc.basisLe t b l f (.inr hrun)
    · intro hn
      obtain ⟨ev, hev, hnb⟩ := lc.storedPoll hn _ _ hq
      refine ⟨ev0, rfl, ?_⟩
      cases r with
      | firstPage _ _ => trivial
      | getDifference => simp [NoBasis] at hnb
    · intro e _ _ a ha
      exact absurd (A.inbox ▸ ha) (no_answer_of_items_nil hnoItems _ _)
  | resetWait t P =>
    obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
    obtain ⟨b, hb⟩ := stored_of_basis lc hq (by simp [NoBasis])
    have heq : c.onTimer = c.effectForHead (.reset c.token P) (.resetAccount c.token P) := by
      unfold State.onTimer; rw [hq]
    rw [heq] at A ⊢
    refine effectForHead_row (hnone := lc.projNone) lc hwf hst hnoItems hq rfl _ _ A trivial rfl (fun _ _ h => by cases h)
      (fun _ _ h => by cases h) ?_ (fun _ _ _ _ h => by rcases h with h | h <;> cases h)
      (fun hn => by rw [hb] at hn; cases hn) (fun _ _ _ => trivial)
    intro p _ hn
    exact absurd (by simp [State.effectForHead, State.runHead, State.bump, State.running?, hq, State.token])
      (hn c.token P).2.1
  | _ => simp [Running.cls] at hcls

/-- The poll's inputs read: it asks from the state read, at most the store's; with none (a store without a state, M8a),
it asks getState. -/
theorem row_read {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {t : Token} (hrun : c.running? = some (.readInputs t)) {inp : PollInputs}
    (hin : ∀ p, inp.stored = some p → 1 ≤ p.pts ∧ p.pts ≤ w.store.pts)
    (A : After w' W (c.onPollInputs inp).effects.toList) :
    LCore W (c.onPollInputs inp).state ∧
      ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.onPollInputs inp).state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
  cases hp : inp.stored with
  | some p =>
    have hpl := (hin p hp).2
    have heq : c.onPollInputs inp = ({ c with stored := inp.stored } : State Unit).effectForHead
        (.request c.token (.getDifference p inp.ptsTotalLimit) 0) (.send c.token (.getDifference p inp.ptsTotalLimit)) := by
      unfold State.onPollInputs; rw [hq]; simp only [hp]; rfl
    rw [heq] at A ⊢
    refine effectForHead_row (c' := { c with stored := inp.stored }) lc hwf hst hnoItems hq rfl
      (.request c.token (.getDifference p inp.ptsTotalLimit) 0) (.send c.token (.getDifference p inp.ptsTotalLimit)) A
      trivial rfl (fun _ _ h => by cases h) (fun _ _ h => by cases h)
      (fun p' hp' _ => by have h' : inp.stored = some p' := hp'; rw [hp] at h'; cases h'; exact hpl) ?_
      (fun hn => by have h' : inp.stored = none := hn; rw [hp] at h'; cases h') ?_ ?_
    · intro t' b l f h; rcases h with h | h <;> cases h; exact hpl
    · intro e _ _ a ha
      exact absurd (A.inbox ▸ ha) (no_answer_of_items_nil hnoItems _ _)
    · intro h
      exfalso
      have := (hin p hp).1
      rw [pts_of_none h] at hpl
      omega
  | none =>
    have heq : c.onPollInputs inp = ({ c with stored := inp.stored } : State Unit).effectForHead
        (.request c.token .firstLaunchBatch 0) (.send c.token .firstLaunchBatch) := by
      unfold State.onPollInputs; rw [hq]; simp only [hp]; rfl
    rw [heq] at A ⊢
    refine effectForHead_row (c' := { c with stored := inp.stored }) lc hwf hst hnoItems hq rfl
      (.request c.token .firstLaunchBatch 0) (.send c.token .firstLaunchBatch) A
      trivial rfl (fun _ _ h => by cases h) (fun _ _ h => by cases h)
      (fun p' hp' _ => by have h' : inp.stored = some p' := hp'; rw [hp] at h'; cases h')
      (fun _ _ _ _ h => by rcases h with h | h <;> cases h)
      (fun _ => ⟨ev0, rfl, trivial⟩) ?_ (fun _ => hp)
    intro e _ _ a ha
    exact absurd (A.inbox ▸ ha) (no_answer_of_items_nil hnoItems _ _)

theorem differencePlan_state {b : AccountState} {a : Answer Unit} {p : WritePlan Unit}
    (h : differencePlan b a = some p) : ∃ x, p.state = some x := by
  cases a <;> simp [differencePlan] at h <;> subst h <;> exact ⟨_, rfl⟩

/-- An answer that covers an entry, written: the commit covers it too. -/
theorem answer_diffCovers {b : AccountState} {a : Answer Unit} {p : WritePlan Unit} (h : differencePlan b a = some p)
    {e : LogEntry} (hc : AnswerCovers a e) :
    (AfterCommit.difference a.isSlice (#[] : Array Unit) (p.state.getD b)).diffCovers e := by
  cases a <;> simp [differencePlan] at h <;> subst h <;> simp [AnswerCovers] at hc <;>
    simp [AfterCommit.diffCovers, Answer.isSlice] <;> exact hc

theorem diffCovers_events {isSlice : Bool} {ev ev' : Array Unit} {st : AccountState} {e : LogEntry}
    (h : (AfterCommit.difference isSlice ev st).diffCovers e) : (AfterCommit.difference isSlice ev' st).diffCovers e := h

/-- The head's request answered: its commit, its retry, the reset's wait. -/
theorem row_answered {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {t : Token} {r : Request} {f : Nat} (hrun : c.running? = some (.request t r f))
    {a : Answer Unit} (hans : Input.answered t a ∈ w.inbox) (hauth : a.isAuthKeyDuplicated = false)
    {srv : Server} {lim : Limits} (hn : 0 < lim.differenceSlice)
    (hok : ∀ b l, r = .getDifference b l → AnswerOk srv lim b l a)
    (A : After w' W (c.onAnswered a).effects.toList) :
    LCore W (c.onAnswered a).state ∧
      ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.onAnswered a).state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
  have hnr := noReset_of' hrun (fun _ _ => ⟨by simp, by simp, fun _ _ _ => by simp⟩)
  have hproj : ∀ p, c.stored = some p → p.pts ≤ w.store.pts := fun p hp => lc.projLe p hp hnr
  have noAns : ∀ t' a', Input.answered t' a' ∉ W.inbox := fun t' a' h => no_answer_of_items_nil hnoItems _ _ (A.inbox ▸ h)
  have hcovA : ∀ e, EntryCovers w.inbox c ⟨.fetchDifference ev0, some (.request t r f)⟩ e → AnswerCovers a e :=
    fun e h => h a hans
  cases r with
  | getDifference b l =>
    obtain ⟨sb, hsb⟩ := stored_of_basis lc hq (by simp [NoBasis])
    have hbasis := lc.basisLe t b l f (.inl hrun)
    have heq0 : c.onAnswered a = c.onDifferenceAnswer b l f a := by unfold State.onAnswered; rw [hq]
    rw [heq0] at A ⊢
    by_cases htl : ∃ P, a = .differenceTooLong P
    · obtain ⟨P, rfl⟩ := htl
      have heq : c.onDifferenceAnswer b l f (.differenceTooLong P) =
          ({ c with resets := c.resets + 1 } : State Unit).effectForHead (.resetWait c.token P)
            (.waitBeforeReset c.token (c.resets + 1)) := rfl
      rw [heq] at A ⊢
      refine effectForHead_row (hnone := lc.projNone) (c' := { c with resets := c.resets + 1 }) lc hwf hst hnoItems hq rfl _ _ A trivial rfl
        (fun _ _ h => by cases h) (fun _ _ h => by cases h) ?_ (fun _ _ _ _ h => by rcases h with h | h <;> cases h)
        (fun hn => by have h' : c.stored = none := hn; rw [hsb] at h'; cases h') (fun _ _ _ => trivial)
      intro p _ hn
      exact absurd (by simp [State.effectForHead, State.runHead, State.bump, State.running?, hq, State.token])
        (hn c.token P).1
    · have hntl : ∀ P, a ≠ .differenceTooLong P := fun P h => htl ⟨P, h⟩
      cases hdp : differencePlan b a with
      | some plan =>
        have heq : c.onDifferenceAnswer b l f a =
            c.commitForHead plan (.difference a.isSlice c.headEvents (plan.state.getD b)) := by
          unfold State.onDifferenceAnswer; split
          · rename_i P; exact absurd rfl (hntl P)
          · rw [hdp]
        rw [heq] at A ⊢
        obtain ⟨x, hx⟩ := differencePlan_state hdp
        refine effectForHead_row (hnone := lc.projNone) lc hwf hst hnoItems hq rfl _ _ A trivial rfl ?_ (fun _ _ h => by cases h)
          (fun p hp _ => hproj p hp) (fun _ _ _ _ h => by rcases h with h | h <;> cases h)
          (fun hn => by rw [hsb] at hn; cases hn) ?_
        · intro t' p h; cases h
          refine ⟨_, rfl, fun s => by simp [AfterCommit.stored, hx], ⟨fun isl ev st h => ?_,
            fun _ _ h => (by cases h)⟩⟩
          simp only [AfterCommit.difference.injEq] at h
          obtain ⟨hsl, _, hst'⟩ := h
          subst hsl
          cases a with
          | differenceSlice m u st0 c0 =>
            simp only [differencePlan, Option.some.injEq] at hdp; subst hdp
            simp only [Option.getD_some] at hst'; subst hst'
            rcases hok b l rfl with (⟨e, he⟩ | ⟨_, he⟩) | ⟨shape, s₀, _, _, hd⟩
            · cases he
            · cases he
            · have := slice_advances hn hd
              exact ⟨b, rfl, rfl, Nat.le_of_lt this, fun _ => this⟩
          | difference m u st0 c0 =>
            simp only [differencePlan, Option.some.injEq] at hdp; subst hdp
            simp only [Option.getD_some] at hst'; subst hst'
            rcases hok b l rfl with (⟨e, he⟩ | ⟨_, he⟩) | ⟨shape, s₀, _, _, hd⟩
            · cases he
            · cases he
            · exact ⟨b, rfl, rfl, Nat.le_of_lt (difference_above hd), fun h => by simp [Answer.isSlice] at h⟩
          | differenceEmpty d sq c0 =>
            simp only [differencePlan, Option.some.injEq] at hdp; subst hdp
            simp only [Option.getD_some] at hst'; subst hst'
            exact ⟨b, rfl, rfl, Nat.le_refl _, fun h => by simp [Answer.isSlice] at h⟩
          | _ => simp [differencePlan] at hdp
        · intro e _ h
          show (AfterCommit.difference a.isSlice c.headEvents (plan.state.getD b)).diffCovers e
          exact diffCovers_events (answer_diffCovers hdp (hcovA e h))
      | none =>
        have heq : c.onDifferenceAnswer b l f a = c.retryForHead (.getDifference b l) (f + 1) := by
          unfold State.onDifferenceAnswer; split
          · rename_i P; exact absurd rfl (hntl P)
          · rw [hdp]; simp [hauth]
        rw [heq] at A ⊢
        refine effectForHead_row (hnone := lc.projNone) lc hwf hst hnoItems hq rfl _ _ A trivial rfl (fun _ _ h => by cases h)
          (fun _ _ h => by cases h) (fun p hp _ => hproj p hp) ?_ (fun hn => by rw [hsb] at hn; cases hn)
          (fun _ _ _ => trivial)
        intro t' b' l' f' h; rcases h with h | h <;> cases h; exact hbasis
  | firstPage _ _ =>
    have heq0 : c.onAnswered a = c.onFirstPageAnswer t f a := by unfold State.onAnswered; rw [hq]
    rw [heq0] at A ⊢
    by_cases hs : ∃ st, a = .firstPage st
    · -- the first launch's commit (M8a, M8b): the head runs it, a reset's item on its way
      obtain ⟨st, rfl⟩ := hs
      have heq : c.onFirstPageAnswer t f (.firstPage st) =
          c.effectForHead (.firstLaunchCommit c.token t st f) (.firstLaunchCommit c.token t st) := rfl
      rw [heq] at A ⊢
      refine effectForHead_row (hnone := lc.projNone) lc hwf hst hnoItems hq rfl _ _ A trivial rfl
        (fun _ _ h => by cases h) (fun _ _ h => by cases h) ?_ (fun _ _ _ _ h => by rcases h with h | h <;> cases h)
        (fun _ => ⟨ev0, rfl, trivial⟩) (fun _ _ _ => trivial)
      intro p _ hn
      exact absurd (by simp [State.effectForHead, State.runHead, State.bump, State.running?, hq, State.token])
        ((hn c.token 0).2.2 t st f)
    · have heq : c.onFirstPageAnswer t f a = c.retryForHead .firstLaunchBatch (f + 1) := by
        unfold State.onFirstPageAnswer; split
        · rename_i st; exact absurd ⟨st, rfl⟩ hs
        · rfl
      rw [heq] at A ⊢
      exact effectForHead_row (hnone := lc.projNone) lc hwf hst hnoItems hq rfl _ _ A trivial rfl
        (fun _ _ h => by cases h) (fun _ _ h => by cases h) (fun p hp _ => hproj p hp)
        (fun _ _ _ _ h => by rcases h with h | h <;> cases h) (fun _ => ⟨ev0, rfl, trivial⟩) (fun _ _ _ => trivial)

/-- A commit's result: the chain goes on, the batch's follow-up runs, the restart arm polls, or the next starts. -/
theorem row_committed {w w' W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) (hst : w'.store = w.store)
    (hnoItems : w'.items = []) {t : Token} {after : AfterCommit Unit} (hrun : c.running? = some (.commit t after))
    {res : CommitResult Unit} (hres : Input.committed t res ∈ w.inbox) (hok : InOk w.store.pts (.committed t res))
    (A : After w' W (c.onCommitted res).effects.toList) :
    LCore W (c.onCommitted res).state ∧
      ∀ e, w'.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.onCommitted res).state e := by
  obtain ⟨op, rest, hq⟩ := head_of_running hrun
  have hv := lc.valid _ (by rw [hq]; exact List.mem_cons_self ..)
  have hidle := idle_rest hwf hq
  have hpq := pop_queue hq
  have hbar0 := barrierCount_pop hq lc.barriers
  have hnr := noReset_commit hrun
  have hproj : ∀ p, c.stored = some p → p.pts ≤ w.store.pts := fun p hp => lc.projLe p hp hnr
  cases res with
  | discarded => exact hok.elim
  | applied ev fp =>
    have hap := lc.appliedLe t ev fp hres after hrun
    have heq0 : c.onCommitted (.applied ev fp) = c.onApplied after ev fp := by unfold State.onCommitted; rw [hq]
    rw [heq0] at A ⊢
    cases after with
    | batch fu st0 =>
      obtain ⟨gs, src, rfl⟩ : ∃ gs src, op = .processBatch gs src := by cases op <;> simp [Entry.valid] at hv ⊢
      obtain ⟨b, hb⟩ := stored_of_head lc hq (fun ev h => by cases h)
      obtain ⟨s', hs'⟩ : ∃ s', st0.or c.stored = some s' := by rw [hb]; cases st0 <;> simp
      have hs'le : s'.pts ≤ w.store.pts := hap s' hs'
      obtain ⟨s1, hs1⟩ : ∃ s1, s1 = ({ c.pop with stored := st0.or c.stored } : State Unit).insertEvents ev.toArray :=
        ⟨_, rfl⟩
      obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue ({ c.pop with stored := st0.or c.stored } : State Unit) ev.toArray
      rw [← hs1] at hmem hcnt hsst
      simp only [hpq] at hmem hcnt
      have hs1idle : Idle s1.queue := by rw [hs1]; exact idle_insertEvents _ _ (by simpa [hpq] using hidle)
      have hs1st : s1.stored = some s' := by rw [hsst]; exact hs'
      have heq : c.onApplied (.batch fu st0) ev fp = s1.afterBatch (fu.orPoll fp) := by rw [hs1]; rfl
      rw [heq] at A ⊢
      have hhead : ∀ e, w.store.pts < e.pts →
          EntryCovers w.inbox c ⟨.processBatch gs src, some (.commit t (.batch fu st0))⟩ e → fu ≠ .apply := by
        intro e hlt h
        simp only [EntryCovers, AfterCommit.batchCovers] at h
        rcases h with h | ⟨s'', hs'', hle⟩
        · exact h
        · rw [hs'] at hs''; cases hs''; omega
      cases hfu : fu.orPoll fp with
      | apply =>
        rw [hfu] at A
        have hfu' : fu = .apply := by unfold FollowUp.orPoll at hfu; split at hfu <;> simp_all
        have heq' : s1.afterBatch .apply = s1.start := rfl
        rw [heq'] at A ⊢
        exact pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq hs1idle (by omega)
          (fun p hp => by rw [hs1st] at hp; cases hp; exact hs'le) (fun hn => by rw [hs1st] at hn; cases hn)
          (fun z hz => .inr (hmem z hz)) (fun e hlt h => absurd hfu' (hhead e hlt h)) inert_nil (by simpa using A)
      | awaitGap =>
        rw [hfu] at A
        have heq' : s1.afterBatch .awaitGap = (s1.append .gapWait).start := rfl
        rw [heq'] at A ⊢
        have hsq : (s1.append .gapWait).queue = s1.queue ++ [⟨.gapWait, none⟩] := rfl
        exact pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq (by rw [hsq]; exact idle_append hs1idle rfl)
          (by rw [hsq, barrierCount_append _ _ rfl]; omega)
          (fun p hp => by have : s1.stored = some p := hp; rw [hs1st] at this; cases this; exact hs'le)
          (fun hn => by have : s1.stored = none := hn; rw [hs1st] at this; cases this)
          (fun z hz => .inr (by rw [hsq]; exact List.mem_append_left _ (hmem z hz)))
          (fun e _ _ => ⟨⟨.gapWait, none⟩, by rw [hsq]; exact List.mem_append_right _ (List.mem_singleton_self _),
            trivial⟩) inert_nil (by simpa using A)
      | poll =>
        rw [hfu] at A
        have heq' : s1.afterBatch .poll = (s1.replaceWith (.fetchDifference #[])).start := rfl
        rw [heq'] at A ⊢
        exact poll_row (hnone := fun h => noStore_false lc hq (by simp [NoBasis]) (by rw [← hst]; exact h)) hs1idle hnoItems (fun p hp => by rw [hs1st] at hp; cases hp; exact hst ▸ hs'le) ⟨s', hs1st⟩ #[]
          inert_nil (by simpa using A)
    | difference isSlice gathered st0 =>
      obtain ⟨ev0, rfl⟩ : ∃ ev, op = .fetchDifference ev := by cases op <;> simp [Entry.valid] at hv ⊢
      have hst0 : st0.pts ≤ w.store.pts := hap st0 rfl
      cases isSlice with
      | true =>
        have heq : c.onApplied (.difference true gathered st0) ev fp =
            (({ c with stored := some st0, resets := 0 } : State Unit).pop.pushFront
              (.fetchDifference (gathered ++ ev.toArray))).start := rfl
        rw [heq] at A ⊢
        have hsq : (({ c with stored := some st0, resets := 0 } : State Unit).pop.pushFront
            (.fetchDifference (gathered ++ ev.toArray))).queue = ⟨.fetchDifference (gathered ++ ev.toArray), none⟩ :: rest := by
          simp [State.pushFront, State.pop, State.rest, hq]
        exact pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq (by rw [hsq]; exact idle_cons rfl hidle)
          (by rw [hsq]; exact barrierCount_front (fun _ _ h => by cases h) _ hbar0)
          (fun p hp => by simp [State.pushFront, State.pop] at hp; subst hp; exact hst0)
          (fun hn => by simp [State.pushFront, State.pop] at hn)
          (fun z hz => .inr (by rw [hsq]; exact List.mem_cons_of_mem _ hz))
          (fun e _ _ => ⟨⟨.fetchDifference (gathered ++ ev.toArray), none⟩, by rw [hsq]; exact List.mem_cons_self ..,
            trivial⟩) inert_nil (by simpa using A)
      | false =>
        have heq : c.onApplied (.difference false gathered st0) ev fp =
            ({ c with stored := some st0, resets := 0 } : State Unit).effectForHead
              (.endChain c.token (gathered ++ ev.toArray)) (.endChain c.token (gathered ++ ev.toArray)) := rfl
        rw [heq] at A ⊢
        refine effectForHead_row (hnone := fun h => (noStore_false lc hq (by simp [NoBasis]) h).elim) (c' := { c with stored := some st0, resets := 0 }) lc hwf hst hnoItems hq rfl _ _ A
          trivial rfl (fun _ _ h => by cases h) (fun _ _ h => by cases h)
          (fun p hp _ => by have : some st0 = some p := hp; cases this; exact hst0)
          (fun _ _ _ _ h => by rcases h with h | h <;> cases h)
          (fun hn => by have : (some st0 : Option AccountState) = none := hn; cases this) ?_
        intro e hlt h
        exfalso
        simp only [EntryCovers, AfterCommit.diffCovers, Bool.false_eq_true, false_or] at h
        omega
    | prebuilt =>
      obtain ⟨f0, rfl⟩ : ∃ f, op = .replayPrebuilt f := by cases op <;> simp [Entry.valid] at hv ⊢
      obtain ⟨b, hb⟩ := stored_of_head lc hq (fun ev h => by cases h)
      have heq : c.onApplied .prebuilt ev fp = (c.pop.insertEvents ev.toArray).start := rfl
      rw [heq] at A ⊢
      obtain ⟨hmem, hcnt, hsst⟩ := insertEvents_queue c.pop ev.toArray
      rw [hpq] at hmem hcnt
      exact pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq (idle_insertEvents _ _ (by rw [hpq]; exact hidle)) (by omega)
        (fun p hp => hproj p (by rw [hsst] at hp; exact hp)) (fun hn => by rw [hsst] at hn; simp [State.pop, hb] at hn)
        (fun z hz => .inr (hmem z hz)) (fun e _ h => by simp [EntryCovers] at h) inert_nil (by simpa using A)
  | rejected f =>
    obtain ⟨p, rfl, _, hp⟩ := hok
    have heq0 : c.onCommitted (.rejected (some p)) = c.onNotWritten after (some p) := by
      unfold State.onCommitted; rw [hq]
    rw [heq0] at A ⊢
    have hidle' : Idle ({ c.pop with stored := some p } : State Unit).queue := by simpa [hpq] using hidle
    have hproj' : ∀ p', ({ c.pop with stored := some p } : State Unit).stored = some p' → p'.pts ≤ w'.store.pts :=
      fun p' h => by have : some p = some p' := h; cases this; exact hst ▸ hp
    cases after with
    | batch fu st0 =>
      have heq : c.onNotWritten (.batch fu st0) (some p) = ({ c.pop with stored := some p } : State Unit).restart #[] := rfl
      rw [heq] at A ⊢
      exact restart_row (hnone := fun h => noStore_false lc hq (by simp [NoBasis]) (by rw [← hst]; exact h)) (s0 := { c.pop with stored := some p }) hidle' hnoItems hproj' ⟨p, rfl⟩ _ A
    | difference isSlice gathered st0 =>
      have heq : c.onNotWritten (.difference isSlice gathered st0) (some p) =
          ({ c.pop with stored := some p, resets := 0 } : State Unit).restart gathered := rfl
      rw [heq] at A ⊢
      exact restart_row (hnone := fun h => noStore_false lc hq (by simp [NoBasis]) (by rw [← hst]; exact h)) (s0 := { c.pop with stored := some p, resets := 0 }) (by simpa [hpq] using hidle) hnoItems
        (fun p' h => by have : some p = some p' := h; cases this; exact hst ▸ hp) ⟨p, rfl⟩ _ A
    | prebuilt =>
      obtain ⟨f0, rfl⟩ : ∃ f, op = .replayPrebuilt f := by cases op <;> simp [Entry.valid] at hv ⊢
      have heq : c.onNotWritten .prebuilt (some p) = ({ c.pop with stored := some p } : State Unit).start := rfl
      rw [heq] at A ⊢
      exact pop_start_row (hnone := noStore_false lc hq (by simp [NoBasis])) lc hwf hst hnoItems hq hidle' (by simpa [hpq] using hbar0)
        (fun p' h => by have : some p = some p' := h; cases this; exact hp) (fun hn => by cases hn)
        (fun z hz => .inr (by simpa [hpq] using hz)) (fun e _ h => by simp [EntryCovers] at h) inert_nil
        (by simpa using A)

/-! ### Inputs that do not answer the head: pushes and the legacy inputs -/

/-- `y` covers at least what `x` does. -/
def Sup (x y : Entry Unit) : Prop := ∀ I c e, EntryCovers I c x e → EntryCovers I c y e

theorem sup_refl (x : Entry Unit) : Sup x x := fun _ _ _ h => h

section Absorb

variable (gs : Array (UpdateGroup Unit)) (src : Unit)

theorem absorb_cons_cons (e e' : Entry Unit) (rest : List (Entry Unit)) :
    absorb (e :: e' :: rest) gs src = e :: absorb (e' :: rest) gs src := rfl

theorem absorb_single (e : Entry Unit) :
    absorb [e] gs src = (match e.op with
      | .batchUpdates queued sources => [{ e with op := .batchUpdates (queued ++ gs) (sources.push src) }]
      | .gapWait => [e]
      | _ => [e, { op := .batchUpdates gs #[src], running := none }]) := by
  obtain ⟨op, r⟩ := e; cases op <;> rfl

/-- What an entry covered, the queue after the push still covers. -/
theorem absorb_sup : ∀ (q : List (Entry Unit)) (x : Entry Unit), x ∈ q → ∃ y ∈ absorb q gs src, Sup x y
  | [], _, h => by cases h
  | [e], x, h => by
    simp only [List.mem_singleton] at h; subst h
    rw [absorb_single]
    obtain ⟨op, r⟩ := x
    cases op with
    | batchUpdates queued sources =>
      refine ⟨_, List.mem_singleton_self _, fun I c e h => ?_⟩
      cases r <;> simp only [EntryCovers, Array.mem_append] at h ⊢ <;> rcases h with h | h <;> simp [h]
    | gapWait => exact ⟨_, List.mem_singleton_self _, sup_refl _⟩
    | _ => exact ⟨_, List.mem_cons_self .., sup_refl _⟩
  | e :: e' :: rest, x, h => by
    rw [absorb_cons_cons]
    rcases List.mem_cons.mp h with rfl | h
    · exact ⟨x, List.mem_cons_self .., sup_refl _⟩
    · obtain ⟨y, hy, hs⟩ := absorb_sup (e' :: rest) x h
      exact ⟨y, List.mem_cons_of_mem _ hy, hs⟩

/-- The pushed groups' entries: a batch holds them, or a trailing gap wait (which covers every entry) drops them. -/
theorem absorb_new : ∀ (q : List (Entry Unit)) (e : LogEntry), (e.group ∈ gs ∨ UpdateGroup.reset ∈ gs) →
    ∃ y ∈ absorb q gs src, ∀ I c, EntryCovers I c y e
  | [], e, h => ⟨_, List.mem_singleton_self _, fun _ _ => h⟩
  | [x], e, h => by
    rw [absorb_single]
    obtain ⟨op, r⟩ := x
    cases op with
    | batchUpdates queued sources =>
      refine ⟨_, List.mem_singleton_self _, fun I c => ?_⟩
      cases r <;> simp only [EntryCovers, Array.mem_append] <;> rcases h with h | h <;> simp [h]
    | gapWait => exact ⟨_, List.mem_singleton_self _, fun I c => gapWait_covers I c r e⟩
    | _ => exact ⟨_, List.mem_cons_of_mem _ (List.mem_singleton_self _), fun _ _ => h⟩
  | x :: x' :: rest, e, h => by
    rw [absorb_cons_cons]
    obtain ⟨y, hy, hc⟩ := absorb_new (x' :: rest) e h
    exact ⟨y, List.mem_cons_of_mem _ hy, hc⟩

theorem absorb_count : ∀ q : List (Entry Unit),
    ((absorb q gs src).filter Entry.isBarrier).length = (q.filter Entry.isBarrier).length
  | [] => by simp [absorb, List.filter_cons, Entry.isBarrier]
  | [x] => by
    rw [absorb_single]
    obtain ⟨op, r⟩ := x
    cases op <;> simp [List.filter_cons, Entry.isBarrier]
  | x :: x' :: rest => by
    rw [absorb_cons_cons]
    have ih := absorb_count (x' :: rest)
    by_cases hx : x.isBarrier = true
    · rw [List.filter_cons_of_pos hx, List.filter_cons_of_pos hx]; simp [ih]
    · rw [List.filter_cons_of_neg hx, List.filter_cons_of_neg hx]; exact ih

theorem absorb_valid : ∀ q : List (Entry Unit), (∀ x ∈ q, x.valid) → ∀ y ∈ absorb q gs src, y.valid
  | [], _, y, hy => by simp [absorb] at hy; subst hy; trivial
  | [x], h, y, hy => by
    have hx := h x (List.mem_singleton_self _)
    rw [absorb_single] at hy
    obtain ⟨op, r⟩ := x
    cases op with
    | batchUpdates queued sources =>
      simp only [List.mem_singleton] at hy; subst hy
      cases r with
      | none => trivial
      | some ρ => cases ρ <;> simp_all [Entry.valid]
    | gapWait => simp only [List.mem_singleton] at hy; subst hy; exact hx
    | _ =>
      simp only [List.mem_cons, List.mem_singleton, List.not_mem_nil, or_false] at hy
      rcases hy with rfl | rfl
      · exact hx
      · trivial
  | x :: x' :: rest, h, y, hy => by
    rw [absorb_cons_cons] at hy
    rcases List.mem_cons.mp hy with rfl | hy
    · exact h y (List.mem_cons_self ..)
    · exact absorb_valid (x' :: rest) (fun z hz => h z (List.mem_cons_of_mem _ hz)) y hy

/-- The head after the push: the head before, or (a lone batch) that batch with the groups added. -/
theorem absorb_head : ∀ (q : List (Entry Unit)) (x : Entry Unit) (rest : List (Entry Unit)),
    absorb q gs src = x :: rest → ∀ y rest0, q = y :: rest0 → x = y ∨ ∃ a b, y.op = .batchUpdates a b
  | [], _, _, _, _, _, h => by cases h
  | [z], x, rest, hx, y, rest0, hy => by
    simp only [List.cons.injEq] at hy; obtain ⟨rfl, rfl⟩ := hy
    rw [absorb_single] at hx
    obtain ⟨op, r⟩ := z
    cases op with
    | batchUpdates a b => exact .inr ⟨a, b, rfl⟩
    | gapWait => simp only [List.cons.injEq] at hx; exact .inl hx.1.symm
    | _ => simp only [List.cons.injEq] at hx; exact .inl hx.1.symm
  | z :: z' :: rest', x, rest, hx, y, rest0, hy => by
    rw [absorb_cons_cons] at hx
    simp only [List.cons.injEq] at hx hy
    exact .inl (hx.1.symm.trans hy.1)

end Absorb

/-- A row that leaves the running head running and its effects none (`start` passes a running head over). -/
theorem keep_row {w W : World} {c c' : State Unit} (lc : LCore w c) {ρ : Running Unit} (hrun : c.running? = some ρ)
    (hrun' : c'.running? = some ρ) (hvalid : ∀ x ∈ c'.queue, x.valid)
    (hbar : (c'.queue.filter Entry.isBarrier).length ≤ 1) (hitems : W.items = w.items)
    (heff : W.effects = w.effects)
    (hproj : ∀ p, c'.stored = some p → NoResetRunning c' → p.pts ≤ W.store.pts)
    (hbasis : ∀ t b l f, (ρ = .request t (.getDifference b l) f ∨ ρ = .retry t (.getDifference b l) f) →
      b.pts ≤ W.store.pts)
    (hpoll : c'.stored = none → ∀ x rest, c'.queue = x :: rest → ∃ ev, x.op = .fetchDifference ev ∧ NoBasis x.running)
    (happ : ∀ t ev fp, Input.committed t (.applied ev fp) ∈ W.inbox → ∀ after, ρ = .commit t after →
      ∀ s', after.stored c'.stored = some s' → s'.pts ≤ W.store.pts)
    (hqd : c'.stored = none → c'.queue ≠ []) (hnone : W.store.state = none → c'.stored = none) : LCore W c' := by
  refine ⟨hvalid, fun _ => by rw [hrun']; rfl, fun x hx => ?_, fun ρ' h => ?_, hbar, hproj, fun t b l f h => ?_,
    fun t p hm => ?_, fun t f hm => ?_, hpoll, fun t ev fp hm after h s' hs' => ?_, hqd, hnone⟩
  · obtain ⟨ρ', h, rfl⟩ := lc.items x (hitems ▸ hx); rw [hrun] at h; cases h; exact ⟨ρ, hrun', rfl⟩
  · rw [hrun'] at h; cases h; exact hitems ▸ lc.pending ρ hrun
  · rw [hrun'] at h; rcases h with h | h <;> cases h
    · exact hbasis t b l f (.inl rfl)
    · exact hbasis t b l f (.inr rfl)
  · obtain ⟨after, h, hpm⟩ := lc.planMatches t p (heff ▸ hm); rw [hrun] at h; exact ⟨after, by rw [hrun']; exact h, hpm⟩
  · have := lc.prebuiltHead t f (heff ▸ hm); rw [hrun] at this; rw [hrun']; exact this
  · rw [hrun'] at h; cases h; exact happ t ev fp hm after rfl s' hs'

/-- With nothing running, no item is on its way. -/
theorem items_nil_of_idle {w : World} {c : State Unit} (lc : LCore w c) (h : c.running? = none) : w.items = [] := by
  cases hi : w.items with
  | nil => rfl
  | cons x _ =>
    obtain ⟨ρ, hρ, _⟩ := lc.items x (by rw [hi]; exact List.mem_cons_self ..)
    rw [h] at hρ; cases hρ

theorem running_nil {c : State Unit} (hq : c.queue = []) : c.running? = none := by
  unfold State.running?; rw [hq]; rfl

/-- The same projection: an entry covers as it did. -/
theorem entryCovers_stored {I : List (Input Unit)} {c c' : State Unit} (hs : c'.stored = c.stored) {x : Entry Unit}
    {e : LogEntry} (h : EntryCovers I c x e) : EntryCovers I c' x e := by
  obtain ⟨op, _ | ρ⟩ := x
  · exact entryCovers_idle' rfl h
  · cases op <;> cases ρ <;> simp only [EntryCovers] at h ⊢ <;> first | exact h | (rw [hs]; exact h)

theorem items_same {w W : World} (A : After w W []) : W.items = w.items := by
  simp only [World.items, A.effects, A.requests, A.inbox, A.timers, A.resets, A.answers, A.firsts, A.firstAnswers, List.append_nil]

theorem noReset_congr {c c' : State Unit} (h : c'.running? = c.running?) (hn : NoResetRunning c) : NoResetRunning c' := by
  intro t P; rw [h]; exact hn t P

/-- A push: an empty queue starts a batch with its groups; a running head goes on, the push absorbed behind it. -/
theorem row_pushed {w W : World} {c : State Unit} (lc : LCore w c) (gs : Array (UpdateGroup Unit)) (src : Unit)
    (A : After w W (c.onPushed gs src).effects.toList) :
    LCore W (c.onPushed gs src).state ∧ ∀ e, w.store.pts < e.pts →
      (QC w.inbox c e ∨ e.group ∈ gs ∨ UpdateGroup.reset ∈ gs) → QC W.inbox (c.onPushed gs src).state e := by
  obtain ⟨c', hc'⟩ : ∃ c', c' = ({ c with queue := absorb c.queue gs src } : State Unit) := ⟨_, rfl⟩
  have heq : c.onPushed gs src = c'.start := by rw [hc']; rfl
  have hcq : c'.queue = absorb c.queue gs src := by rw [hc']
  have hcs : c'.stored = c.stored := by rw [hc']
  rw [heq] at A ⊢
  cases hq : c.queue with
  | nil =>
    have hrun := running_nil hq
    have hnoItems := items_nil_of_idle lc hrun
    have hsome : ∃ b, c.stored = some b := by
      cases hs : c.stored with
      | some b => exact ⟨b, rfl⟩
      | none => exact absurd hq (lc.storedQueued hs)
    obtain ⟨b, hb⟩ := hsome
    have hcq' : c'.queue = [⟨.batchUpdates gs #[src], none⟩] := by rw [hcq, hq]; rfl
    have P : StartPre w c' :=
      ⟨(by rw [hcq']; intro x hx; simp at hx), fun x rest h => (by rw [hcq'] at h; cases h; rfl),
        (by rw [hcq']; simp [List.filter_cons, Entry.isBarrier]), hnoItems,
        fun p hp => lc.projLe p (hcs ▸ hp) (fun t P => by rw [hrun]; simp),
        fun hn => (by rw [hcs, hb] at hn; cases hn), fun hn => (by rw [hcs, hb] at hn; cases hn),
        fun h => by rw [hcs]; exact lc.projNone h⟩
    obtain ⟨lc', cm⟩ := start_ok P inert_nil (by simpa using A)
    refine ⟨lc', fun e hlt h => ?_⟩
    rcases h with ⟨x, hx, _⟩ | h
    · rw [hq] at hx; cases hx
    · obtain ⟨y, hy, hc⟩ := absorb_new gs src [] e h
      exact cm e hlt y (by rw [hcq, hq]; exact hy) (hc _ _)
  | cons x rest =>
    obtain ⟨ρ, hrun⟩ := Option.isSome_iff_exists.mp (lc.started (by rw [hq]; simp))
    have hrun' : c'.running? = some ρ := by
      unfold State.running?; rw [hcq, running_absorb]; exact hrun
    rw [start_running hrun'] at A ⊢
    simp only [Stepped.none, Array.toList_empty] at A ⊢
    have hi := items_same A
    refine ⟨keep_row (hnone := fun h => by rw [hcs]; exact lc.projNone (by rw [← A.store]; exact h))
      lc hrun hrun' (by rw [hcq]; exact absorb_valid gs src _ lc.valid)
      (by rw [hcq, absorb_count]; exact lc.barriers)
      hi (by rw [A.effects, List.append_nil]) (fun p hp hn => A.store ▸ lc.projLe p (hcs ▸ hp) (noReset_congr (hrun.trans hrun'.symm) hn))
      (fun t b l f h => A.store ▸ lc.basisLe t b l f (by rw [hrun]; rcases h with h | h <;> simp [h]))
      ?_ (fun t ev fp hm after h s' hs' => A.store ▸ lc.appliedLe t ev fp (A.inbox ▸ hm) after (by rw [hrun, h]) s'
        (hcs ▸ hs'))
      (fun _ h => by
        obtain ⟨y, hy, _⟩ := absorb_sup gs src c.queue x (by rw [hq]; exact List.mem_cons_self ..)
        rw [← hcq, h] at hy; cases hy), ?_⟩
    · intro hn y rest' hy
      obtain ⟨ev, hev, hnb⟩ := lc.storedPoll (hcs ▸ hn) x rest hq
      rcases absorb_head gs src c.queue y rest' (hcq ▸ hy) x rest hq with rfl | ⟨a, b', hab⟩
      · exact ⟨ev, hev, hnb⟩
      · rw [hev] at hab; cases hab
    · intro e hlt h
      rcases h with ⟨y, hy, hc⟩ | h
      · obtain ⟨z, hz, hs⟩ := absorb_sup gs src c.queue y hy
        exact ⟨z, hcq ▸ hz, entryCovers_stored hcs (A.inbox ▸ hs _ _ _ hc)⟩
      · obtain ⟨z, hz, hc⟩ := absorb_new gs src c.queue e h
        exact ⟨z, hcq ▸ hz, hc _ _⟩

/-- A row that edits the queue behind (or the op of) a running head, emitting nothing: every old entry has one that
covers at least as much, and a poll head stays. -/
theorem row_keepQueue {w W : World} {c c' : State Unit} (lc : LCore w c) {x0 : Entry Unit} {rest : List (Entry Unit)}
    (hq : c.queue = x0 :: rest) (hrun' : c'.running? = c.running?) (hstored : c'.stored = c.stored)
    (hvalid : ∀ x ∈ c'.queue, x.valid) (hbar : (c'.queue.filter Entry.isBarrier).length ≤ 1) (hne : c'.queue ≠ [])
    (hsup : ∀ x ∈ c.queue, ∃ y ∈ c'.queue, Sup x y)
    (hhead : ∀ y rest', c'.queue = y :: rest' → (∃ ev, x0.op = .fetchDifference ev) → y = x0)
    (A : After w W []) :
    LCore W c' ∧ ∀ e, w.store.pts < e.pts → QC w.inbox c e → QC W.inbox c' e := by
  obtain ⟨ρ, hrun⟩ := Option.isSome_iff_exists.mp (lc.started (by rw [hq]; simp))
  have hi := items_same A
  refine ⟨keep_row (hnone := fun h => by rw [hstored]; exact lc.projNone (by rw [← A.store]; exact h))
    lc hrun (hrun'.trans hrun) hvalid hbar hi (by rw [A.effects, List.append_nil])
    (fun p hp hn => A.store ▸ lc.projLe p (hstored ▸ hp) (noReset_congr hrun'.symm hn))
    (fun t b l f h => A.store ▸ lc.basisLe t b l f (by rw [hrun]; rcases h with h | h <;> simp [h]))
    ?_ (fun t ev fp hm after h s' hs' => A.store ▸ lc.appliedLe t ev fp (A.inbox ▸ hm) after (by rw [hrun, h]) s'
      (hstored ▸ hs')) (fun _ => hne), ?_⟩
  · intro hn y rest' hy
    obtain ⟨ev, hev, hnb⟩ := lc.storedPoll (hstored ▸ hn) x0 rest hq
    rw [hhead y rest' hy ⟨ev, hev⟩]; exact ⟨ev, hev, hnb⟩
  · intro e _ ⟨x, hx, hc⟩
    obtain ⟨y, hy, hs⟩ := hsup x hx
    exact ⟨y, hy, entryCovers_stored hstored (A.inbox ▸ hs _ _ _ hc)⟩

/-- An op appended (a custom operation, a prebuilt replay, a barrier where none is queued): an empty queue starts it,
a running head goes on. -/
theorem row_append {w W : World} {c : State Unit} (lc : LCore w c) (op : Op Unit)
    (hbar : ((c.queue ++ [({ op, running := none } : Entry Unit)]).filter Entry.isBarrier).length ≤ 1)
    (A : After w W (c.append op).start.effects.toList) :
    LCore W (c.append op).start.state ∧ ∀ e, w.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.append op).start.state e := by
  have hcq : (c.append op).queue = c.queue ++ [({ op, running := none } : Entry Unit)] := rfl
  cases hq : c.queue with
  | nil =>
    have hrun := running_nil hq
    have hnoItems := items_nil_of_idle lc hrun
    obtain ⟨b, hb⟩ : ∃ b, c.stored = some b := by
      cases hs : c.stored with
      | some b => exact ⟨b, rfl⟩
      | none => exact absurd hq (lc.storedQueued hs)
    have hcq' : (c.append op).queue = [({ op, running := none } : Entry Unit)] := by rw [hcq, hq]; rfl
    have P : StartPre w (c.append op) :=
      ⟨(by rw [hcq']; intro x hx; simp at hx), fun x rest h => (by rw [hcq'] at h; cases h; rfl),
        (by rw [hcq']; have := hbar; rw [hq, List.nil_append] at this; exact this), hnoItems,
        fun p hp => lc.projLe p hp (fun t P => by rw [hrun]; simp),
        fun hn => (by have : c.stored = none := hn; rw [hb] at this; cases this),
        fun hn => (by have : c.stored = none := hn; rw [hb] at this; cases this), lc.projNone⟩
    obtain ⟨lc', _⟩ := start_ok P inert_nil (by simpa using A)
    exact ⟨lc', fun e _ ⟨x, hx, _⟩ => by rw [hq] at hx; cases hx⟩
  | cons x rest =>
    obtain ⟨ρ, hrun⟩ := Option.isSome_iff_exists.mp (lc.started (by rw [hq]; simp))
    have hrun' : (c.append op).running? = some ρ := by rw [running_append]; exact hrun
    rw [start_running hrun'] at A ⊢
    simp only [Stepped.none, Array.toList_empty] at A ⊢
    refine row_keepQueue lc hq (by rw [hrun', hrun]) rfl ?_ (by rw [hcq, hq]; exact hq ▸ hbar) (by rw [hcq]; simp)
      (fun y hy => ⟨y, by rw [hcq]; exact List.mem_append_left _ hy, sup_refl y⟩) ?_ A
    · intro y hy
      rw [hcq] at hy
      rcases List.mem_append.mp hy with hy | hy
      · exact lc.valid y hy
      · simp only [List.mem_singleton] at hy; subst hy; trivial
    · intro y rest' hy _
      rw [hcq, hq] at hy; simp only [List.cons_append, List.cons.injEq] at hy; exact hy.1.symm

/-! ### A barrier's subscriber joins or leaves -/

theorem joinBarrier_spec (sub : Nat) : ∀ (q q' : List (Entry Unit)), joinBarrier sub q = some q' →
    ∃ pre x post subs inc, q = pre ++ x :: post ∧ x.op = .stateBarrier subs inc ∧
      (∀ y ∈ pre, y.isBarrier = false) ∧ q' = pre ++ { x with op := .stateBarrier (subs ++ [sub]) inc } :: post
  | [], _, h => by cases h
  | e :: rest, q', h => by
    unfold joinBarrier at h
    split at h
    · rename_i subs inc hop
      cases h
      exact ⟨[], e, rest, subs, inc, rfl, hop, fun _ h => (by cases h), rfl⟩
    · rename_i hop
      cases hj : joinBarrier sub rest with
      | none => rw [hj] at h; cases h
      | some r =>
        rw [hj] at h; cases h
        obtain ⟨pre, x, post, subs, inc, h1, h2, h3, h4⟩ := joinBarrier_spec sub rest r hj
        refine ⟨e :: pre, x, post, subs, inc, by rw [h1]; rfl, h2, fun y hy => ?_, by rw [h4]; rfl⟩
        rcases List.mem_cons.mp hy with rfl | hy
        · obtain ⟨op, r'⟩ := y; cases op <;> simp_all [Entry.isBarrier]
        · exact h3 y hy

theorem joinBarrier_none (sub : Nat) : ∀ q : List (Entry Unit), joinBarrier sub q = none → ∀ x ∈ q, x.isBarrier = false
  | [], _, _, h => by cases h
  | e :: rest, h, x, hx => by
    unfold joinBarrier at h
    split at h
    · cases h
    · rename_i hop
      cases hj : joinBarrier sub rest with
      | some r => rw [hj] at h; cases h
      | none =>
        rcases List.mem_cons.mp hx with rfl | hx
        · obtain ⟨op, r'⟩ := x; cases op <;> simp_all [Entry.isBarrier]
        · exact joinBarrier_none sub rest hj x hx

theorem barrierCount_mid (pre post : List (Entry Unit)) (y : Entry Unit) :
    ((pre ++ y :: post).filter Entry.isBarrier).length =
      (pre.filter Entry.isBarrier).length + (if y.isBarrier then 1 else 0) + (post.filter Entry.isBarrier).length := by
  simp only [List.filter_append, List.filter_cons, List.length_append]
  split <;> simp <;> omega

theorem barrier_sup {x y : Entry Unit} {subs inc : _} (hx : x.op = .stateBarrier subs inc) : Sup x y := by
  intro I c e h
  obtain ⟨op, r⟩ := x; simp only at hx; subst hx
  cases r <;> simp [EntryCovers] at h

/-- A subscriber joins the first barrier, or a barrier is appended where none is queued. -/
theorem row_barrierAdded {w W : World} {c : State Unit} (lc : LCore w c) (sub : Nat)
    (A : After w W (c.onBarrierAdded sub).effects.toList) :
    LCore W (c.onBarrierAdded sub).state ∧
      ∀ e, w.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.onBarrierAdded sub).state e := by
  cases hj : joinBarrier sub c.queue with
  | none =>
    have heq : c.onBarrierAdded sub = (c.append (.stateBarrier [sub] #[])).start := by
      unfold State.onBarrierAdded; rw [hj]
    rw [heq] at A ⊢
    have hnb := joinBarrier_none sub c.queue hj
    refine row_append lc _ ?_ A
    rw [List.filter_append]
    have : c.queue.filter Entry.isBarrier = [] := List.filter_eq_nil_iff.mpr (fun x hx => by simp [hnb x hx])
    rw [this]; simp [List.filter_cons, Entry.isBarrier]
  | some q' =>
    have heq : c.onBarrierAdded sub = Stepped.none { c with queue := q' } := by
      unfold State.onBarrierAdded; rw [hj]
    rw [heq] at A ⊢
    simp only [Stepped.none, Array.toList_empty] at A ⊢
    obtain ⟨pre, x, post, subs, inc, h1, h2, h3, h4⟩ := joinBarrier_spec sub c.queue q' hj
    have hne : c.queue ≠ [] := by rw [h1]; simp
    obtain ⟨x0, rest, hq⟩ : ∃ x0 rest, c.queue = x0 :: rest := by
      cases hq : c.queue with
      | nil => exact absurd hq hne
      | cons x0 rest => exact ⟨x0, rest, rfl⟩
    have hx' : ({ x with op := .stateBarrier (subs ++ [sub]) inc } : Entry Unit).isBarrier = x.isBarrier := by
      obtain ⟨op, r⟩ := x; simp only at h2; subst h2; rfl
    refine row_keepQueue lc hq ?_ rfl ?_ ?_ (by simp only; rw [h4]; simp) ?_ ?_ A
    · unfold State.running?; simp only; rw [h4, h1]
      cases pre with
      | nil => simp
      | cons p ps => simp
    · intro y hy
      simp only at hy; rw [h4] at hy
      rcases List.mem_append.mp hy with hy | hy
      · exact lc.valid y (by rw [h1]; exact List.mem_append_left _ hy)
      · rcases List.mem_cons.mp hy with rfl | hy
        · have hv := lc.valid x (by rw [h1]; exact List.mem_append_right _ (List.mem_cons_self ..))
          obtain ⟨op, r⟩ := x; simp only at h2 hv ⊢; subst h2
          cases r with
          | none => trivial
          | some ρ => cases ρ <;> simp_all [Entry.valid]
        · exact lc.valid y (by rw [h1]; exact List.mem_append_right _ (List.mem_cons_of_mem _ hy))
    · simp only; rw [h4]
      have := lc.barriers; rw [h1] at this
      rw [barrierCount_mid] at this ⊢
      rw [hx']; exact this
    · intro y hy
      rw [h1] at hy
      rcases List.mem_append.mp hy with hy | hy
      · exact ⟨y, by simp only; rw [h4]; exact List.mem_append_left _ hy, sup_refl y⟩
      · rcases List.mem_cons.mp hy with rfl | hy
        · exact ⟨_, by simp only; rw [h4]; exact List.mem_append_right _ (List.mem_cons_self ..), barrier_sup h2⟩
        · exact ⟨y, by simp only; rw [h4]; exact List.mem_append_right _ (List.mem_cons_of_mem _ hy), sup_refl y⟩
    · intro y rest' hy ⟨ev, hev⟩
      simp only at hy; rw [h4] at hy
      cases pre with
      | nil =>
        simp only [List.nil_append] at h1; rw [hq] at h1
        simp only [List.cons.injEq] at h1; obtain ⟨rfl, _⟩ := h1
        rw [h2] at hev; cases hev
      | cons p ps =>
        simp only [List.cons_append] at h1 hy; rw [hq] at h1
        simp only [List.cons.injEq] at h1 hy; rw [h1.1, ← hy.1]

theorem withoutSubscriber_isBarrier (sub : Nat) (e : Entry Unit) : (e.withoutSubscriber sub).isBarrier = e.isBarrier := by
  obtain ⟨op, r⟩ := e; cases op <;> rfl

theorem withoutSubscriber_plain (sub : Nat) {e : Entry Unit} (h : e.isBarrier = false) : e.withoutSubscriber sub = e := by
  obtain ⟨op, r⟩ := e; cases op <;> simp_all [Entry.isBarrier, Entry.withoutSubscriber]

theorem withoutSubscriber_sup (sub : Nat) (e : Entry Unit) : Sup e (e.withoutSubscriber sub) := by
  cases hb : e.isBarrier
  · rw [withoutSubscriber_plain sub hb]; exact sup_refl e
  · obtain ⟨op, r⟩ := e
    cases op <;> simp [Entry.isBarrier] at hb
    exact barrier_sup rfl

/-- A subscriber leaves every barrier. -/
theorem row_barrierRemoved {w W : World} {c : State Unit} (lc : LCore w c) (sub : Nat)
    (A : After w W []) :
    LCore W { c with queue := c.queue.map (Entry.withoutSubscriber sub) } ∧ ∀ e, w.store.pts < e.pts →
      QC w.inbox c e → QC W.inbox { c with queue := c.queue.map (Entry.withoutSubscriber sub) } e := by
  obtain ⟨c', hc'⟩ : ∃ c', c' = ({ c with queue := c.queue.map (Entry.withoutSubscriber sub) } : State Unit) :=
    ⟨_, rfl⟩
  rw [← hc']
  have hcq : c'.queue = c.queue.map (Entry.withoutSubscriber sub) := by rw [hc']
  have hcs : c'.stored = c.stored := by rw [hc']
  cases hq : c.queue with
  | nil =>
    have hnoItems := items_nil_of_idle lc (running_nil hq)
    obtain ⟨b, hb⟩ : ∃ b, c.stored = some b := by
      cases hs : c.stored with
      | some b => exact ⟨b, rfl⟩
      | none => exact absurd hq (lc.storedQueued hs)
    refine ⟨lcore_empty (hnone := fun h => by rw [hcs]; exact lc.projNone (by rw [← A.store]; exact h))
      (by rw [hcq, hq]; rfl) (by rw [items_same A]; exact hnoItems)
      (fun p hp => A.store ▸ lc.projLe p (hcs ▸ hp) (fun t P => by rw [running_nil hq]; simp)) ⟨b, hcs ▸ hb⟩, ?_⟩
    intro e _ ⟨x, hx, _⟩; rw [hq] at hx; cases hx
  | cons x0 rest =>
    rw [hq] at hcq
    refine row_keepQueue lc hq ?_ hcs ?_ ?_ (by rw [hcq]; simp) ?_ ?_ A
    · unfold State.running?; rw [hcq, hq]; simp [withoutSubscriber_running]
    · intro y hy; rw [hcq] at hy
      obtain ⟨z, hz, rfl⟩ := List.mem_map.mp hy
      have hv := lc.valid z (by rw [hq]; exact hz)
      cases hb : z.isBarrier
      · rw [withoutSubscriber_plain sub hb]; exact hv
      · obtain ⟨op, r⟩ := z
        cases op <;> simp [Entry.isBarrier] at hb
        cases r with
        | none => trivial
        | some ρ => cases ρ <;> simp_all [Entry.valid, Entry.withoutSubscriber]
    · rw [hcq, List.filter_map, List.length_map]
      have : (Entry.isBarrier ∘ Entry.withoutSubscriber sub) = Entry.isBarrier := by
        funext e; exact withoutSubscriber_isBarrier sub e
      rw [this, ← hq]; exact lc.barriers
    · intro y hy
      rw [hq] at hy
      exact ⟨_, by rw [hcq]; exact List.mem_map_of_mem hy, withoutSubscriber_sup sub y⟩
    · intro y rest' hy ⟨ev, hev⟩
      rw [hcq] at hy; simp only [List.map_cons, List.cons.injEq] at hy
      rw [← hy.1]; exact withoutSubscriber_plain sub (by obtain ⟨op, r⟩ := x0; simp only at hev; subst hev; rfl)

/-- What a processing batch covers does not depend on the projection, above the projection. -/
theorem entryCovers_restored {I : List (Input Unit)} {c c' : State Unit} {x : Entry Unit} {e : LogEntry} {n : Nat}
    (hproj : ∀ t after p, x.running = some (.commit t after) → c.stored = some p → p.pts ≤ n) (hlt : n < e.pts)
    (h : EntryCovers I c x e) : EntryCovers I c' x e := by
  obtain ⟨op, _ | ρ⟩ := x
  · exact entryCovers_idle' rfl h
  · cases op <;> cases ρ <;> simp only [EntryCovers] at h ⊢ <;> try exact h
    rename_i gs src t after
    cases after with
    | batch fu st0 =>
      simp only [AfterCommit.batchCovers] at h ⊢
      rcases h with h | ⟨s', hs', hle⟩
      · exact .inl h
      · cases st0 with
        | some a => exact .inr ⟨s', hs', hle⟩
        | none =>
          simp only [Option.none_or] at hs'
          have := hproj t _ s' rfl hs'; omega
    | _ => exact h

/-- Every value of `AfterCommit.stored`: one state whatever the projection, or the projection. -/
theorem afterStored_cases (after : AfterCommit Unit) :
    (∃ x, ∀ s, after.stored s = some x) ∨ ∀ s, after.stored s = s := by
  cases after with
  | batch fu st0 => cases st0 with
    | some a => exact .inl ⟨a, fun s => rfl⟩
    | none => exact .inr fun s => by simp [AfterCommit.stored]
  | difference _ _ st => exact .inl ⟨st, fun _ => rfl⟩
  | prebuilt => exact .inr fun _ => rfl

/-- The foreground: the projection is the store's state. -/
theorem row_storeChanged {w W : World} {c : State Unit} (lc : LCore w c) (hwf : WF c) {st : AccountState}
    (hst : w.store.state = some st) (hpts : st.pts = w.store.pts) (A : After w W []) :
    LCore W { c with stored := w.store.state } ∧ ∀ e, w.store.pts < e.pts →
      QC w.inbox c e → QC W.inbox { c with stored := w.store.state } e := by
  obtain ⟨c', hc'⟩ : ∃ c', c' = ({ c with stored := w.store.state } : State Unit) := ⟨_, rfl⟩
  rw [← hc']
  have hcq : c'.queue = c.queue := by rw [hc']
  have hcs : c'.stored = some st := by rw [hc', hst]
  have hcr : c'.running? = c.running? := by unfold State.running?; rw [hcq]
  have hi := items_same A
  have hcov : ∀ e, w.store.pts < e.pts → QC w.inbox c e → QC W.inbox c' e := by
    intro e hlt ⟨x, hx, hc⟩
    refine ⟨x, hcq ▸ hx, A.inbox ▸ entryCovers_restored (n := w.store.pts) ?_ hlt hc⟩
    intro t after p hr hp
    exact lc.projLe p hp (noReset_commit (running_head hwf hx hr))
  cases hq : c.queue with
  | nil =>
    have hnoItems := items_nil_of_idle lc (running_nil hq)
    exact ⟨lcore_empty (hnone := fun h => by rw [A.store, hst] at h; cases h) (by rw [hcq, hq]) (by rw [hi]; exact hnoItems)
      (fun p hp => by rw [hcs] at hp; cases hp; rw [A.store]; omega) ⟨st, hcs⟩, hcov⟩
  | cons x0 rest =>
    obtain ⟨ρ, hrun⟩ := Option.isSome_iff_exists.mp (lc.started (by rw [hq]; simp))
    refine ⟨keep_row (hnone := fun h => by rw [A.store, hst] at h; cases h)
      lc hrun (hcr.trans hrun) (by rw [hcq]; exact lc.valid) (by rw [hcq]; exact lc.barriers) hi
      (by rw [A.effects, List.append_nil])
      (fun p hp _ => by rw [hcs] at hp; cases hp; rw [A.store]; omega)
      (fun t b l f h => A.store ▸ lc.basisLe t b l f (by rw [hrun]; rcases h with h | h <;> simp [h]))
      (fun hn => by rw [hcs] at hn; cases hn) ?_ (fun _ => by rw [hcq, hq]; simp), hcov⟩
    intro t ev fp hm after h s' hs'
    rw [A.store]
    rcases afterStored_cases after with ⟨x, hx⟩ | hx
    · rw [hx] at hs'
      exact lc.appliedLe t ev fp (A.inbox ▸ hm) after (by rw [hrun, h]) s' (by rw [hx]; exact hs')
    · rw [hx, hcs] at hs'; cases hs'; omega

/-- The launch: a fresh core polls. -/
theorem row_launched {w W : World} (hnoItems : w.items = []) (policy : Policy)
    (A : After w W ((Account.initial policy : State Unit).onLaunched).effects.toList) :
    LCore W ((Account.initial policy : State Unit).onLaunched).state ∧
      ∀ e, w.store.pts < e.pts → ∃ y ∈ ((Account.initial policy : State Unit).onLaunched).state.queue,
        EntryCovers W.inbox ((Account.initial policy : State Unit).onLaunched).state y e := by
  have heq : (Account.initial policy : State Unit).onLaunched =
      ((Account.initial policy : State Unit).replaceWith (.fetchDifference #[])).start := rfl
  rw [heq] at A ⊢
  have hq : ((Account.initial policy : State Unit).replaceWith (.fetchDifference #[])).queue =
      [⟨.fetchDifference #[], none⟩] := by simp [State.replaceWith, Account.initial, mergedBarrier]
  have P : StartPre w ((Account.initial policy : State Unit).replaceWith (.fetchDifference #[])) :=
    ⟨(by rw [hq]; intro x hx; simp at hx), fun x rest h => (by rw [hq] at h; cases h; rfl),
      (by rw [hq]; simp [List.filter_cons, Entry.isBarrier]), hnoItems,
      fun p hp => (by simp [State.replaceWith, Account.initial] at hp),
      fun _ x rest h => (by rw [hq] at h; cases h; exact ⟨_, rfl⟩), fun _ => (by rw [hq]; simp), fun _ => rfl⟩
  obtain ⟨lc, cm⟩ := start_ok P inert_nil (by simpa using A)
  exact ⟨lc, fun e hlt => cm e hlt ⟨.fetchDifference #[], none⟩ (by rw [hq]; exact List.mem_singleton_self _) trivial⟩

/-! ### The coordinator's context ended -/

/-- A state with the same queue and projection, after inert effects: only its status or its channel-reset field moved. -/
theorem lcore_sameQueue {w W : World} {c c' : State Unit} (lc : LCore w c) (hq : c'.queue = c.queue)
    (hs : c'.stored = c.stored) {E : List (Effect Unit)} (hE : Inert E) (A : After w W E) : LCore W c' := by
  have hrun : c'.running? = c.running? := by unfold State.running?; rw [hq]
  have hitems : W.items = w.items := by
    simp only [World.items, A.effects, A.requests, A.inbox, A.timers, A.resets, A.answers, A.firsts, A.firstAnswers, List.filterMap_append,
      hE.1, List.append_nil]
  have heff : ∀ x, x ∈ W.effects → x ∈ w.effects ∨ x ∈ E := fun x hx => by
    rw [A.effects] at hx; exact List.mem_append.mp hx
  refine ⟨fun x hx => lc.valid x (hq ▸ hx), fun h => by rw [hrun]; exact lc.started (hq ▸ h), fun x hx => ?_,
    fun ρ h => ?_, hq ▸ lc.barriers, fun p hp hn => ?_, fun t b l f h => ?_, fun t p hm => ?_, fun t f hm => ?_,
    fun hn x rest h => lc.storedPoll (hs ▸ hn) x rest (hq ▸ h), fun t ev fp hm after h s' hs' => ?_,
    fun hn => hq ▸ lc.storedQueued (hs ▸ hn), fun h => by rw [hs]; exact lc.projNone (by rw [← A.store]; exact h)⟩
  · rw [hitems] at hx; rw [hrun]; exact lc.items x hx
  · rw [hrun] at h; rw [hitems]; exact lc.pending ρ h
  · rw [A.store]; exact lc.projLe p (hs ▸ hp) (noReset_congr hrun.symm hn)
  · rw [A.store]; exact lc.basisLe t b l f (hrun ▸ h)
  · rcases heff _ hm with hm | hm
    · obtain ⟨after, h1, h2⟩ := lc.planMatches t p hm; exact ⟨after, hrun ▸ h1, h2⟩
    · exact absurd hm (hE.2.1 t p)
  · rcases heff _ hm with hm | hm
    · exact hrun ▸ lc.prebuiltHead t f hm
    · exact absurd hm (hE.2.2 t f)
  · rw [A.store]; exact lc.appliedLe t ev fp (A.inbox ▸ hm) after (hrun ▸ h) s' (hs ▸ hs')

/-- The foreground over a store without a state (M8a): the projection was none already. -/
theorem row_storeChanged_none {w W : World} {c : State Unit} (lc : LCore w c) (hst : w.store.state = none)
    (A : After w W []) :
    LCore W { c with stored := w.store.state } ∧ ∀ e, w.store.pts < e.pts →
      QC w.inbox c e → QC W.inbox { c with stored := w.store.state } e := by
  have hc : ({ c with stored := w.store.state } : State Unit) = c := by rw [hst, ← lc.projNone hst]
  rw [hc]
  exact ⟨lcore_sameQueue lc rfl rfl inert_nil (by simpa using A), fun e _ ⟨x, hx, hcv⟩ => ⟨x, hx, A.inbox ▸ hcv⟩⟩

/-- `start` with the head already running, or nothing queued, does nothing. -/
theorem start_idleOrRunning {w : World} {c c' : State Unit} (lc : LCore w c) (hq : c'.queue = c.queue) :
    c'.start = Stepped.none c' := by
  cases hcq : c.queue with
  | nil => exact start_nil (hq.trans hcq)
  | cons x rest =>
    obtain ⟨ρ, hρ⟩ := Option.isSome_iff_exists.mp (lc.started (by rw [hcq]; simp))
    exact start_running (ρ := ρ) (by unfold State.running? at hρ ⊢; rw [hq]; exact hρ)

theorem head_running {w : World} {c : State Unit} (lc : LCore w c) :
    ∀ x rest, c.queue = x :: rest → x.running.isSome := by
  intro x rest hq
  have := lc.started (by rw [hq]; simp)
  unfold State.running? at this; rw [hq] at this; simpa using this

/-- The coordinator's context ended without events (the world's): the queue and the projection stay, a waiting
cycle goes idle. -/
theorem row_channelResetsEnded {w W : World} {c : State Unit} (lc : LCore w c)
    (A : After w W (c.onChannelResetsEnded none).effects.toList) :
    LCore W (c.onChannelResetsEnded none).state ∧
      ∀ e, w.store.pts < e.pts → QC w.inbox c e → QC W.inbox (c.onChannelResetsEnded none).state e := by
  have shape : (c.onChannelResetsEnded none).state.queue = c.queue ∧
      (c.onChannelResetsEnded none).state.stored = c.stored ∧ Inert (c.onChannelResetsEnded none).effects.toList := by
    unfold State.onChannelResetsEnded
    split
    · exact ⟨rfl, rfl, by simp [Stepped.none, Inert]⟩
    · split
      · rw [finish_andThen]
        have hst : ({ ({ c with channelResets := .none } : State Unit).insertEvents (none : Option Unit).toArray with
            status := .idle } : State Unit).start = Stepped.none _ :=
          start_idleOrRunning lc (by simp [State.insertEvents])
        rw [hst]
        refine ⟨by simp [Stepped.none, State.insertEvents], by simp [Stepped.none, State.insertEvents], ?_⟩
        simpa [Stepped.none] using inert_status .idle
      · exact ⟨rfl, rfl, by simp [Stepped.none, Inert]⟩
  obtain ⟨hq, hs, hE⟩ := shape
  refine ⟨lcore_sameQueue lc hq hs hE A, fun e _ ⟨x, hx, hc⟩ => ⟨x, hq ▸ hx, ?_⟩⟩
  exact entryCovers_stored hs (A.inbox ▸ hc)

end Proofs
