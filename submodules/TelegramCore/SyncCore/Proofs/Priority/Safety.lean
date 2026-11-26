import Proofs.Priority.Machine
import Model.PriorityWorld
import Proofs.World.Safety
import Proofs.World.ChannelSafety
import Proofs.History.Safety
import Proofs.History.Live
import Proofs.ReadState.Safety
import Proofs.Outbox.Safety

/-!
The priority world's safety (M7 Task 3; never trails):

- Every move of a `PWorld` is a move of the M3 world or leaves it as it was (`pw_step_main`), so `PReachable w` gives
  `Reachable w.main` (`pw_main_reachable`) and every M3 safety theorem holds of a held world as it is:
  `pw_agrees_always`, `pw_pts_monotone`, `pw_deletes_only_known`, `pw_channel_agrees_always`,
  `pw_extension_never_resets`. The hold only keeps a move from happening (`pw_holds_keeps`: the held effect stays).
- `ext_leaves_priority`: the extension's moves leave the priority machine and its timers as they were.
- `pw_report_sound` (`chatListCurrent_sound` over the world): a move that brings the phase to `chatListCurrent` leaves a
  world where its definition holds: the chain committed, the first page read with no hole above it, and none of its
  channels with work in the app's channel machine (`PWorld.pageCurrent`).
- `pInv_always`: the machine is the app's (not the extension's), and a hold has its cap's timer on its way.
- The domain worlds' holds: `hh_reachable`, `rh_reachable`, `oh_reachable` (a held run is the domain world's own run), so
  `hh_agrees_always`, `hh_hmInv_always`, `rh_rsInv_always`, `rh_owed_always`, `oh_obInv_always` and `oh_no_lost_change`
  hold as they are; `hh_hold_keeps`, `rh_hold_keeps`, `oh_hold_keeps`: a hold or a release changes nothing the domain
  world keeps, and a held want's move is not taken (the want stays where the world keeps it).
-/

namespace Model

open SyncCore SyncCore.Priority

/-! ### The M3 world beneath -/

@[simp] theorem PWorld.feed_main (w : PWorld) (x : Priority.Input) : (w.feed x).main = w.main := rfl
@[simp] theorem PWorld.refresh_main (w : PWorld) : w.refresh.main = w.main := rfl
@[simp] theorem PWorld.feedOpt_main (w : PWorld) (x : Option Priority.Input) : (w.feedOpt x).main = w.main := by
  cases x <;> rfl

theorem PWorld.afterMain_kill (w : PWorld) (m : World) : w.afterMain .kill m = { main := m } := rfl

theorem PWorld.afterMain_ext (w : PWorld) (c : Choice) (m : World) (he : c.isExt = true) :
    w.afterMain c m = { w with main := m } := by
  cases c <;> simp_all [PWorld.afterMain, Choice.isExt]

theorem PWorld.afterMain_other (w : PWorld) (c : Choice) (m : World) (hk : c ≠ .kill) (he : c.isExt = false) :
    w.afterMain c m = ({ w with main := m } : PWorld).refresh.feedOpt (w.main.priorityInput c) := by
  cases c <;> simp_all [PWorld.afterMain, Choice.isExt]

@[simp] theorem PWorld.afterMain_main (w : PWorld) (c : Choice) (m : World) : (w.afterMain c m).main = m := by
  by_cases hk : c = .kill
  · subst hk; rfl
  · cases he : c.isExt
    · rw [PWorld.afterMain_other w c m hk he]; simp
    · rw [PWorld.afterMain_ext w c m he]

theorem PWorld.next_mainChoice {w w' : PWorld} {c : Choice} (h : w.next (.main c) = some w') :
    w.holds c = false ∧ ∃ m, w.main.next c = some m ∧ w' = w.afterMain c m := by
  simp only [PWorld.next] at h
  split at h
  · cases h
  · rename_i hh
    cases hm : w.main.next c with
    | none => simp [hm] at h
    | some m =>
      simp only [hm, Option.map_some, Option.some.injEq] at h
      exact ⟨by simpa using hh, m, rfl, h.symm⟩

theorem PWorld.next_main {w w' : PWorld} {c : PChoice} (h : w.next c = some w') :
    w'.main = w.main ∨ ∃ c', w.main.next c' = some w'.main := by
  cases c with
  | main c =>
    obtain ⟨_, m, hm, rfl⟩ := PWorld.next_mainChoice h
    exact Or.inr ⟨c, by rw [PWorld.afterMain_main]; exact hm⟩
  | firstPage cs hole =>
    simp only [PWorld.next] at h
    split at h
    · cases h; exact Or.inl rfl
    · cases h
  | fireCap i =>
    simp only [PWorld.next] at h
    cases ht : w.timers[i]? with
    | none => simp [ht] at h
    | some t => simp only [ht, Option.map_some, Option.some.injEq] at h; subst h; exact Or.inl rfl

theorem pw_step_main {w w' : PWorld} (s : PStep w w') : w'.main = w.main ∨ Step w.main w'.main := by
  obtain ⟨c, h⟩ := s
  rcases PWorld.next_main h with he | ⟨c', hc'⟩
  · exact Or.inl he
  · exact Or.inr (.next c' hc')

theorem pw_main_reachable {w : PWorld} (h : PReachable w) : Reachable w.main := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit h1 h2 h3 => exact .initial shape baseDate limits policy ptsTotalLimit h1 h2 h3
  | fresh shape baseDate limits policy ptsTotalLimit resetPage h1 h2 h3 =>
    exact .fresh shape baseDate limits policy ptsTotalLimit resetPage h1 h2 h3
  | step _ s ih =>
    rcases pw_step_main s with he | hs
    · exact he ▸ ih
    · exact .step ih hs

theorem pw_agrees_always {w : PWorld} (h : PReachable w) : Agrees w.main.store w.main.server :=
  Proofs.agrees_always (pw_main_reachable h)

theorem pw_channel_agrees_always {w : PWorld} (h : PReachable w) :
    ∀ c ∈ w.main.server.channels, ChannelAgrees w.main.store w.main.server w.main.chan.left c.id :=
  Proofs.channel_agrees_always (pw_main_reachable h)

theorem pw_pts_monotone {w w' : PWorld} (h : PReachable w) (s : PStep w w') :
    w.main.store.pts ≤ w'.main.store.pts ∨
      ∃ x ∈ w.main.accountResetAnswers, w'.main.store.acct = (w.main.store.resetTo x.2.2 x.2.1).acct ∧
        w'.main.store.pts = x.2.1 := by
  rcases pw_step_main s with he | hs
  · exact .inl (he ▸ Nat.le_refl _)
  · exact Proofs.pts_monotone (pw_main_reachable h) hs

theorem pw_deletes_only_known {w w' : PWorld} (h : PReachable w) (s : PStep w w') (id : Nat) {m : StoredMessage}
    (before : w.main.store.message id = some m) (after : w'.main.store.message id = none) :
    w'.main.server.record id = none ∨
      ∃ x ∈ w.main.accountResetAnswers, w'.main.store.acct = (w.main.store.resetTo x.2.2 x.2.1).acct ∧
        ∃ t ∈ x.2.2, t.peer = m.peer ∧ t.top.all (· < id) = true := by
  rcases pw_step_main s with he | hs
  · rw [he, before] at after; cases after
  · exact Proofs.deletes_only_known (pw_main_reachable h) hs id before after

theorem pw_extension_never_resets {w : PWorld} (h : PReachable w) :
    (∀ c, w.main.ext = some c → SyncCore.Account.ExtensionProofs.RF c) ∧ ∀ e ∈ w.main.extEffects, e.isReset = false :=
  Proofs.extension_never_resets (pw_main_reachable h)

/-- The hold keeps the move from happening: the effect stays in the M3 world's list. -/
theorem pw_holds_keeps (w : PWorld) (c : Choice) (h : w.holds c = true) : w.next (.main c) = none := by
  simp [PWorld.next, h]

/-! ### The extension and the priority machine -/

theorem ext_leaves_priority {w w' : PWorld} {c : Choice} (hc : c.isExt = true) (h : w.next (.main c) = some w') :
    w'.prio = w.prio ∧ w'.timers = w.timers := by
  obtain ⟨_, m, _, rfl⟩ := PWorld.next_mainChoice h
  rw [PWorld.afterMain_ext w c m hc]
  exact ⟨rfl, rfl⟩

/-! ### The machine's invariant over the world -/

/-- The priority machine is the app's, and a hold has its cap's timer on its way. -/
structure PInv (w : PWorld) : Prop where
  kind : w.prio.policy.kind = .mainApp
  timerOk : w.prio.timerOk
  timer : ∀ t, w.prio.timer = some t → t ∈ w.timers

theorem startedTimers_mem {t : Token} {m : Nat} {es : Array Priority.Effect} (h : Effect.startTimer t m ∈ es) :
    t ∈ startedTimers es := by
  unfold startedTimers
  exact List.mem_filterMap.mpr ⟨_, Array.mem_toList_iff.mpr h, rfl⟩

theorem PInv.feed {w : PWorld} (hi : PInv w) (x : Priority.Input) : PInv (w.feed x) where
  kind := by simp only [PWorld.feed]; rw [step_policy]; exact hi.kind
  timerOk := step_timerOk _ _ hi.timerOk
  timer := by
    intro t ht
    simp only [PWorld.feed] at ht ⊢
    rcases step_timer _ _ t ht with h1 | ⟨m, hm⟩
    · exact List.mem_append_left _ (hi.timer t h1)
    · exact List.mem_append_right _ (startedTimers_mem hm)

theorem PInv.feedOpt {w : PWorld} (hi : PInv w) (x : Option Priority.Input) : PInv (w.feedOpt x) := by
  cases x
  · exact hi
  · exact hi.feed _

theorem PInv.withMain {w : PWorld} (hi : PInv w) (m : World) : PInv { w with main := m } :=
  ⟨hi.kind, hi.timerOk, hi.timer⟩

theorem pInv_initial (m : World) : PInv { main := m } where
  kind := rfl
  timerOk := rfl
  timer := fun t ht => by simp [Priority.initial] at ht

theorem mem_eraseIdx_of_ne {l : List Token} {i : Nat} {a b : Token} (ha : a ∈ l) (hb : l[i]? = some b) (hne : a ≠ b) :
    a ∈ l.eraseIdx i := by
  obtain ⟨j, hj, hja⟩ := List.getElem_of_mem ha
  rw [List.mem_eraseIdx_iff_getElem?]
  refine ⟨j, fun hji => ?_, by simp [hj, hja]⟩
  subst hji
  rw [List.getElem?_eq_getElem hj, hja] at hb
  exact hne (Option.some.inj hb)

theorem PInv.next {w w' : PWorld} (hi : PInv w) {c : PChoice} (h : w.next c = some w') : PInv w' := by
  cases c with
  | main c =>
    obtain ⟨_, m, _, rfl⟩ := PWorld.next_mainChoice h
    by_cases hk : c = .kill
    · subst hk; rw [PWorld.afterMain_kill]; exact pInv_initial m
    · cases he : c.isExt
      · rw [PWorld.afterMain_other w c m hk he]; exact ((hi.withMain m).feed _).feedOpt _
      · rw [PWorld.afterMain_ext w c m he]; exact hi.withMain m
  | firstPage cs hole =>
    simp only [PWorld.next] at h
    split at h
    · cases h; exact hi.feed _
    · cases h
  | fireCap i =>
    simp only [PWorld.next] at h
    cases ht : w.timers[i]? with
    | none => simp [ht] at h
    | some t =>
      simp only [ht, Option.map_some, Option.some.injEq] at h
      subst h
      refine ⟨by simp only [PWorld.feed]; rw [step_policy]; exact hi.kind, step_timerOk _ _ hi.timerOk, ?_⟩
      intro t' ht'
      simp only [PWorld.feed] at ht' ⊢
      rcases step_timer _ _ t' ht' with h1 | ⟨m, hm⟩
      · apply List.mem_append_left
        refine mem_eraseIdx_of_ne (hi.timer t' h1) ht fun hne => ?_
        subst hne
        have hheld : w.prio.held = true := by have := hi.timerOk; unfold State.timerOk at this; simp [this, h1]
        have := timerFired_releases w.prio t' hi.kind h1 hheld
        have hok := step_timerOk w.prio (.timerFired t') hi.timerOk
        unfold State.timerOk at hok
        rw [this, ht'] at hok
        cases hok
      · exact List.mem_append_right _ (startedTimers_mem hm)

theorem pInv_always {w : PWorld} (h : PReachable w) : PInv w := by
  induction h with
  | initial => exact pInv_initial _
  | fresh => exact pInv_initial _
  | step _ s ih => obtain ⟨c, hc⟩ := s; exact ih.next hc

/-! ### `chatListCurrent` is sound over the world -/

theorem World.priorityInput_cases {w : World} {c : Choice} {y : Priority.Input} (h : w.priorityInput c = some y) :
    y = .chainStarted ∨ y = .chainEnded ∨ y = .idle := by
  unfold World.priorityInput at h
  split at h
  · split at h <;> simp_all
  · cases h

theorem initial_phase : (Priority.initial {}).phase = .catchingUp := rfl

/-- The current page of the machine over the world it reads: `State.current` with the work read from the app's
channel machine. -/
theorem pageCurrent_of_current {w : PWorld} (hc : w.prio.current = true)
    (hp : w.prio.pending = w.main.pagePending w.prio.firstPage) : w.pageCurrent := by
  simp only [State.current, Bool.and_eq_true, Bool.not_eq_true', List.all_eq_true] at hc
  obtain ⟨⟨⟨h1, h2⟩, h3⟩, h4⟩ := hc
  refine ⟨h1, h2, h3, fun ch hch => ?_⟩
  have := h4 ch hch
  rw [hp] at this
  simpa using this

/-- `chatListCurrent_sound` over the world: a move that brings the phase to `chatListCurrent` leaves a world where its
definition holds, the first page's channels' work read from the app's channel machine. -/
theorem pw_report_sound {w w' : PWorld} {c : PChoice} (hi : PInv w) (h : w.next c = some w')
    (hp : w'.prio.phase = .chatListCurrent) (h0 : w.prio.phase ≠ .chatListCurrent) : w'.pageCurrent := by
  cases c with
  | main c =>
    obtain ⟨_, m, _, rfl⟩ := PWorld.next_mainChoice h
    by_cases hk : c = .kill
    · subst hk; rw [PWorld.afterMain_kill] at hp; exact absurd hp (by simp [initial_phase])
    · cases he : c.isExt
      · rw [PWorld.afterMain_other w c m hk he] at hp ⊢
        -- the host's read of the work, then what it saw of the account's effect
        have hrk : (w.prio.step (.pending (m.pagePending w.prio.firstPage))).state.policy.kind = .mainApp := by
          rw [step_policy]; exact hi.kind
        have hrp := step_pending w.prio (m.pagePending w.prio.firstPage) hi.kind
        have hrsound : (w.prio.step (.pending (m.pagePending w.prio.firstPage))).state.phase = .chatListCurrent →
            (w.prio.step (.pending (m.pagePending w.prio.firstPage))).state.current = true := fun hrp' =>
          chatListCurrent_sound w.prio _ hrp' h0
        cases hx : w.main.priorityInput c with
        | none =>
          simp only [hx, PWorld.feedOpt, PWorld.refresh, PWorld.feed] at hp ⊢
          refine pageCurrent_of_current (hrsound hp) ?_
          show _ = m.pagePending _
          rw [hrp.1, hrp.2]
        | some y =>
          simp only [hx, PWorld.feedOpt, PWorld.refresh, PWorld.feed] at hp ⊢
          have hy := World.priorityInput_cases hx
          have hkeep := step_firstPage (w.prio.step (.pending (m.pagePending w.prio.firstPage))).state y
            (by rcases hy with h | h | h <;> simp [h])
          apply pageCurrent_of_current
          · by_cases hr0 : (w.prio.step (.pending (m.pagePending w.prio.firstPage))).state.phase = .chatListCurrent
            · rcases hy with rfl | rfl | rfl
              · exact absurd hp (by rw [step_main _ _ hrk]; simp [State.stepMain, (onChainStarted_fields _).2.2.2.1])
              · exact (chainEnded_keeps _ hrk hr0 (hrsound hr0)).2
              · exact absurd hp (by rw [step_main _ _ hrk]; simp [State.stepMain, (onIdle_fields _).2.2.2.1])
            · exact chatListCurrent_sound _ y hp hr0
          · show _ = m.pagePending _
            rw [hkeep.1, hkeep.2, hrp.1, hrp.2]
      · rw [PWorld.afterMain_ext w c m he] at hp; exact absurd hp h0
  | firstPage cs hole =>
    simp only [PWorld.next] at h
    split at h
    · cases h
      simp only [PWorld.feed] at hp ⊢
      have hk := step_firstPageInput w.prio (cs.map (⟨·⟩)) hole (w.main.pagePending (cs.map (⟨·⟩))) hi.kind
      refine pageCurrent_of_current (chatListCurrent_sound _ _ hp h0) ?_
      show (w.prio.step _).state.pending = w.main.pagePending (w.prio.step _).state.firstPage
      rw [hk.1, hk.2]
    · cases h
  | fireCap i =>
    simp only [PWorld.next] at h
    cases ht : w.timers[i]? with
    | none => simp [ht] at h
    | some t =>
      simp only [ht, Option.map_some, Option.some.injEq] at h
      subst h
      simp only [PWorld.feed] at hp
      rw [timerFired_phase] at hp
      exact absurd hp h0

/-! ### The domain worlds' holds -/

theorem hh_reachable {w : HHeldWorld} (h : HHReachable w) : HReachable w.h := by
  induction h with
  | initial chats nextId spaces h1 h2 h3 => exact .initial chats nextId spaces h1 h2 h3
  | @step w c w' _ hn ih =>
    cases c with
    | inner c =>
      simp only [HHeldWorld.next] at hn
      split at hn
      · cases hn
      · cases hm : w.h.next c with
        | none => simp [hm] at hn
        | some h' => simp only [hm, Option.map_some, Option.some.injEq] at hn; subst hn; exact .step ih hm
    | hold => simp only [HHeldWorld.next, Option.some.injEq] at hn; subst hn; exact ih
    | release => simp only [HHeldWorld.next, Option.some.injEq] at hn; subst hn; exact ih
  | kill _ ih => exact .kill ih
  | launch _ hc ih => exact .launch ih hc

theorem hh_agrees_always {w : HHeldWorld} (h : HHReachable w) : HAgrees w.h := history_agrees_always (hh_reachable h)

theorem hh_hmInv_always {w : HHeldWorld} (h : HHReachable w) : HMInv w.h := hmInv_always (hh_reachable h)

theorem hh_hold_keeps (w : HHeldWorld) :
    (w.next .hold).map (·.h) = some w.h ∧ (w.next .release).map (·.h) = some w.h ∧
      ∀ c, w.held = true → c.heldBack = true → w.next (.inner c) = none := by
  refine ⟨rfl, rfl, fun c hh hc => ?_⟩
  simp [HHeldWorld.next, hh, hc]

theorem rh_reachable {x : RHeldWorld} (h : RHReachable x) : RReachable x.w := by
  induction h with
  | initial hr => exact hr
  | @step x c x' _ hn ih =>
    cases c with
    | inner c =>
      simp only [RHeldWorld.next] at hn
      split at hn
      · cases hn
      · cases hm : x.w.next c with
        | none => simp [hm] at hn
        | some w' => simp only [hm, Option.map_some, Option.some.injEq] at hn; subst hn; exact .step ih (.next c hm)
    | hold => simp only [RHeldWorld.next, Option.some.injEq] at hn; subst hn; exact ih
    | release => simp only [RHeldWorld.next, Option.some.injEq] at hn; subst hn; exact ih

theorem rh_rsInv_always {x : RHeldWorld} (h : RHReachable x) : RsInv x.w.rs := rsInv_always (rh_reachable h)

theorem rh_owed_always {x : RHeldWorld} (h : RHReachable x) : ∀ c ∈ x.w.rs.chats, c.owed :=
  rs_owed_always (rh_reachable h)

theorem rh_hold_keeps (x : RHeldWorld) :
    (x.next .hold).map (·.w) = some x.w ∧ (x.next .release).map (·.w) = some x.w ∧
      ∀ c, x.held = true → x.w.heldBack c = true → x.next (.inner c) = none := by
  refine ⟨rfl, rfl, fun c hh hc => ?_⟩
  simp [RHeldWorld.next, hh, hc]

theorem oh_reachable {x : OHeldWorld} (h : OHReachable x) : OReachable x.w := by
  induction h with
  | initial hr => exact hr
  | @step x c x' _ hn ih =>
    cases c with
    | inner c =>
      simp only [OHeldWorld.next] at hn
      split at hn
      · cases hn
      · cases hm : x.w.next c with
        | none => simp [hm] at hn
        | some w' => simp only [hm, Option.map_some, Option.some.injEq] at hn; subst hn; exact .step ih (.next c hm)
    | hold => simp only [OHeldWorld.next, Option.some.injEq] at hn; subst hn; exact ih
    | release => simp only [OHeldWorld.next, Option.some.injEq] at hn; subst hn; exact ih

theorem oh_obInv_always {x : OHeldWorld} (h : OHReachable x) : ObInv x.w.ob := obInv_always (oh_reachable h)

theorem oh_no_lost_change {x : OHeldWorld} (h : OHReachable x) :
    ∀ c ∈ x.w.ob.localChanges, x.w.ob.inOutbox c ∨ x.w.ob.serverReflects c ∨ x.w.ob.superseded c ∨
      x.w.ob.definitelyRejected c :=
  ob_no_lost_change (oh_reachable h)

theorem oh_hold_keeps (x : OHeldWorld) :
    (x.next .hold).map (·.w) = some x.w ∧ (x.next .release).map (·.w) = some x.w ∧
      ∀ c, x.held = true → x.w.heldBack c = true → x.next (.inner c) = none := by
  refine ⟨rfl, rfl, fun c hh hc => ?_⟩
  simp [OHeldWorld.next, hh, hc]

end Model
