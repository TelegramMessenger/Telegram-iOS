import Proofs.Refresh.Machine
import Model.RefreshWorld
import Model.PriorityWorld
import Proofs.World.Safety
import Proofs.World.ChannelSafety
import Proofs.ChatList.Link

/-!
The refresh world's safety (launch sync time, Part 4a, Task 5; never trails):

- Every refresh move leaves the M3 world as it was (`rx_step_main`), so `RXReachable w` gives `Reachable w.main`
  (`rx_main_reachable`) and every M3 safety theorem holds of the combined world as it is (`rx_agrees_always`,
  `rx_channel_agrees_always`, `rx_extension_never_resets`); the extension's moves leave the refresh world as it was
  (`ext_leaves_refresh`). The M3 world's own theorems hold with `Choice.dropOther`, the refresh push's loss.
- `RxSafe` (`rxSafe_always`): the machine runs exactly when the app's core does over a store with a state; without it
  nothing is in flight; its state is one the machine `Reaches`, launched, held exactly when the host says; and while held
  no send is pending.
- `rx_held_sends_subset`: while held, a `perform` issues no request (the host performs each step's effects before it
  feeds the next input, so a hold finds no send pending; the machine sends nothing while held, `rx_held_sends_nothing`),
  and no move leaves a new send pending while the world stays held (`rx_held_no_new_send`).
- `rx_slots_reachable`: the machine's state in every reachable world is `slotsOk`: at most `cap` (4) requests in
  flight within their lease (Part 4e: past it a request runs on outside the cap), at most one request per entry, their
  tokens distinct.
-/

namespace SyncCore.Refresh

theorem startTimer_held (s : State) (e : Entry) (ms : Nat) : (s.startTimer e ms).state.held = s.held := rfl

theorem andThen_start_held' (st : Stepped) : (st.andThen State.start).state.held = st.state.held := start_held _

/-- Only the launch and the hold move the machine's hold. -/
theorem step_held (s : State) (x : Input) (hl : ∀ h, x ≠ .launched h) (hh : ∀ on, x ≠ .held on) :
    (s.step x).state.held = s.held := by
  cases x with
  | launched h => exact absurd rfl (hl h)
  | held on => exact absurd rfl (hh on)
  | due e => exact start_held _
  | sessionReset => exact start_held _
  | answered t next =>
    simp only [State.step]
    split
    · rfl
    · rw [andThen_start_held']; split <;> rfl
  | failed t =>
    simp only [State.step]
    split
    · rfl
    · rw [andThen_start_held']; rfl
  | timerFired t =>
    simp only [State.step]
    split
    · exact start_held _
    · split
      · exact start_held _
      · rfl

theorem step_held_on (s : State) (on : Bool) : (s.step (.held on)).state.held = on := start_held _

theorem step_launched_held (s : State) (h : Bool) : (s.step (.launched h)).state.held = h := start_held _

theorem step_launched_launched (s : State) (h : Bool) : (s.step (.launched h)).state.launched = true :=
  start_launched _

theorem step_launched (s : State) (x : Input) (hs : s.launched = true) : (s.step x).state.launched = true := by
  cases x with
  | launched h => exact start_launched _
  | held on => exact (start_launched _).trans hs
  | due e => exact (start_launched _).trans hs
  | sessionReset => exact (start_launched _).trans hs
  | answered t next =>
    simp only [State.step]
    split
    · exact hs
    · simp only [Stepped.andThen]; rw [start_launched]; split <;> exact hs
  | failed t =>
    simp only [State.step]
    split
    · exact hs
    · simp only [Stepped.andThen]; rw [start_launched]; exact hs
  | timerFired t =>
    simp only [State.step]
    split
    · rw [start_launched]; exact hs
    · split
      · rw [start_launched]; exact hs
      · exact hs

end SyncCore.Refresh

namespace Model

open SyncCore SyncCore.Refresh

/-! ### The M3 world, and the extension -/

theorem rx_step_main {w w' : RXWorld} {c : RxChoice} (h : w.next (.rx c) = some w') : w'.main = w.main := by
  simp only [RXWorld.next, Option.map_eq_some_iff] at h
  obtain ⟨rx, _, rfl⟩ := h; rfl

theorem rx_main_reachable {w : RXWorld} (h : RXReachable w) : Reachable w.main := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit hn hd hc =>
    exact Reachable.initial shape baseDate limits policy ptsTotalLimit hn hd hc
  | fresh shape baseDate limits policy ptsTotalLimit resetPage hn hd hc =>
    exact Reachable.fresh shape baseDate limits policy ptsTotalLimit resetPage hn hd hc
  | step _ hs ih =>
    obtain ⟨c, hc⟩ := hs
    cases c with
    | main c =>
      simp only [RXWorld.next, Option.map_eq_some_iff] at hc
      obtain ⟨m, hm, rfl⟩ := hc
      exact Reachable.step ih (Step.next c hm)
    | rx c => rw [rx_step_main hc]; exact ih

theorem rx_agrees_always {w : RXWorld} (h : RXReachable w) : Agrees w.main.store w.main.server :=
  Proofs.agrees_always (rx_main_reachable h)

theorem rx_channel_agrees_always {w : RXWorld} (h : RXReachable w) :
    ∀ c ∈ w.main.server.channels, ChannelAgrees w.main.store w.main.server w.main.chan.left c.id :=
  Proofs.channel_agrees_always (rx_main_reachable h)

theorem rx_extension_never_resets {w : RXWorld} (h : RXReachable w) :
    (∀ c, w.main.ext = some c → SyncCore.Account.ExtensionProofs.RF c) ∧ ∀ e ∈ w.main.extEffects, e.isReset = false :=
  Proofs.extension_never_resets (rx_main_reachable h)

/-- The notification extension's moves (every one: its launch and kill, its requests performed, answered or failed, its
inputs delivered, its timers fired) leave the refresh world as it was: the extension runs no refresh. -/
theorem ext_leaves_refresh (rx : RefreshWorld) (main : World) (c : Choice) (hc : c.isExt = true) :
    rx.afterMain main c = rx := by
  cases c <;> simp [Choice.isExt] at hc <;> rfl

/-! ### What the refresh world's operations do -/

theorem rx_feed_some {rx : RefreshWorld} {s : State} (h : rx.core = some s) (x : Input) :
    rx.feed x = { rx with core := some (s.step x).state, effects := rx.effects ++ (s.step x).effects.toList } := by
  simp [RefreshWorld.feed, h]

theorem rx_feed_none {rx : RefreshWorld} (h : rx.core = none) (x : Input) : rx.feed x = rx := by
  simp [RefreshWorld.feed, h]

theorem rx_feed_core_isSome (rx : RefreshWorld) (x : Input) : (rx.feed x).core.isSome = rx.core.isSome := by
  unfold RefreshWorld.feed; split <;> simp_all

theorem rx_feed_fields (rx : RefreshWorld) (x : Input) :
    (rx.feed x).entries = rx.entries ∧ (rx.feed x).held = rx.held ∧ (rx.feed x).requests = rx.requests ∧
      (rx.feed x).inbox = rx.inbox ∧ (rx.feed x).timers = rx.timers ∧ (rx.feed x).pushes = rx.pushes := by
  unfold RefreshWorld.feed; split <;> exact ⟨rfl, rfl, rfl, rfl, rfl, rfl⟩

theorem rx_update_core (rx : RefreshWorld) (e : Entry) (f : RxEntryWorld → RxEntryWorld) :
    (rx.update e f).core = rx.core := rfl

theorem rx_owe_core (rx : RefreshWorld) (e : Entry) : (rx.owe e).core = rx.core := rfl

theorem rx_oweTimed_eq (rx : RefreshWorld) (t : Token) :
    ∃ entries, rx.oweTimed t = { rx with entries } := by
  unfold RefreshWorld.oweTimed; split
  · exact ⟨_, rfl⟩
  · exact ⟨rx.entries, rfl⟩

theorem rx_performEffect_fields (rx : RefreshWorld) (e : Effect) :
    (rx.performEffect e).core = rx.core ∧ (rx.performEffect e).effects = rx.effects ∧
      (rx.performEffect e).held = rx.held ∧ (rx.performEffect e).inbox = rx.inbox := by
  cases e <;> exact ⟨rfl, rfl, rfl, rfl⟩

/-- Every refresh move keeps whether the machine runs. -/
theorem rx_next_core_isSome {rx rx' : RefreshWorld} {c : RxChoice} (h : rx.next c = some rx') :
    rx'.core.isSome = rx.core.isSome := by
  cases c with
  | perform i =>
    simp only [RefreshWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, _, rfl⟩ := h; rw [(rx_performEffect_fields _ e).1]
  | answer i | fail i | fire i =>
    simp only [RefreshWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨_, _, rfl⟩ := h; rfl
  | deliver i =>
    simp only [RefreshWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨m, _, rfl⟩ := h
      cases m with
      | answered t e v => rw [RefreshWorld.deliverMsg, rx_feed_core_isSome]; rfl
      | failed t => rw [RefreshWorld.deliverMsg, rx_feed_core_isSome]
      | timerFired t =>
        rw [RefreshWorld.deliverMsg, rx_feed_core_isSome]
        obtain ⟨_, he⟩ := rx_oweTimed_eq { rx with inbox := rx.inbox.eraseIdx i } t
        rw [he]
    · cases h
  | serverChange e sig =>
    simp only [RefreshWorld.next] at h
    split at h <;> (simp only [Option.some.injEq] at h; subst h; rfl)
  | deliverPush i =>
    simp only [RefreshWorld.next] at h
    split at h
    · simp only [Option.map_eq_some_iff] at h
      obtain ⟨_, _, rfl⟩ := h; rw [rx_feed_core_isSome]; rfl
    · cases h
  | hold =>
    simp only [RefreshWorld.next] at h
    split at h
    · cases h
    · simp only [Option.some.injEq] at h; subst h; rw [rx_feed_core_isSome]
  | release =>
    simp only [RefreshWorld.next, Option.some.injEq] at h; subst h; rw [rx_feed_core_isSome]
  | refreshRequested e =>
    simp only [RefreshWorld.next] at h
    split at h
    · simp only [Option.some.injEq] at h; subst h; rw [rx_feed_core_isSome]; rfl
    · cases h

/-- What an M3 step does to the refresh world, by kind. -/
theorem afterMain_cases (rx : RefreshWorld) (main : World) (c : Choice) :
    c = .kill ∨ c = .launch ∨ (∃ i, c = .commitFirstLaunch i) ∨
      ((c = .deliverReset ∨ c = .deliverCoveredReset) ∧ rx.afterMain main c = rx.sessionReset) ∨
      (∃ i, c = .dropOther i ∧ rx.afterMain main c = { rx with pushes := rx.pushes.eraseIdx i }) ∨
      rx.afterMain main c = rx := by
  cases c <;> simp [RefreshWorld.afterMain]

/-! ### The safety invariant -/

/-- The machine runs exactly when the app's core does over a store with a state; without it nothing is in flight; its
state is one the machine reaches, launched, held as the host says; while held no send is pending. -/
structure RxSafe (w : RXWorld) : Prop where
  link : w.rx.core.isSome = (w.main.core.isSome && w.main.store.state.isSome)
  off : w.rx.core = none → w.rx.effects = [] ∧ w.rx.requests = [] ∧ w.rx.inbox = [] ∧ w.rx.timers = []
  core : ∀ s, w.rx.core = some s → Reaches s ∧ s.launched = true ∧ s.held = w.rx.held
  heldQuiet : w.rx.held = true → ∀ e ∈ w.rx.effects, e.isSend = false

/-- A machine step from a running core: the result is reached and launched, its hold the world's next one, and while
held it adds no send. -/
theorem rxSafe_feed {rx : RefreshWorld} {s : State} (hs : rx.core = some s) (hr : Reaches s) (hl : s.launched = true)
    (x : Input) (held' : Bool) (hheld : (s.step x).state.held = held')
    (hq : held' = true → ∀ e ∈ rx.effects, e.isSend = false) :
    (∀ s', (rx.feed x).core = some s' → Reaches s' ∧ s'.launched = true ∧ s'.held = held') ∧
      (held' = true → ∀ e ∈ (rx.feed x).effects, e.isSend = false) := by
  rw [rx_feed_some hs]
  refine ⟨fun s' h' => ?_, fun hh e he => ?_⟩
  · simp only [Option.some.injEq] at h'; subst h'
    exact ⟨.step x hr, step_launched s x hl, hheld⟩
  · simp only [List.mem_append] at he
    rcases he with he | he
    · exact hq hh e he
    · have := rx_held_sends_nothing s x (hheld.trans hh) e (Array.mem_def.mpr he)
      simpa using this

/-- A hold or a release: the world's word and the machine's move together; a hold finds no send pending. -/
theorem rxSafe_held {main : World} {rx : RefreshWorld} (S : RxSafe { main, rx }) (b : Bool)
    (hq : b = true → ∀ e ∈ rx.effects, e.isSend = false) :
    RxSafe { main, rx := ({ rx with held := b } : RefreshWorld).feed (.held b) } := by
  rcases Option.eq_none_or_eq_some rx.core with hc | ⟨s, hc⟩
  · have hc' : ({ rx with held := b } : RefreshWorld).core = none := hc
    rw [rx_feed_none hc']
    exact ⟨S.link, S.off, (fun s h => by rw [hc'] at h; cases h), fun h e he => hq h e he⟩
  · have hc' : ({ rx with held := b } : RefreshWorld).core = some s := hc
    obtain ⟨hr, hl, _⟩ := S.core s hc
    obtain ⟨hcore, hq'⟩ := rxSafe_feed hc' hr hl (.held b) b (step_held_on s b) hq
    refine ⟨?_, fun h => ?_, fun s' h => ?_, fun h e he => ?_⟩
    · show (({ rx with held := b } : RefreshWorld).feed (.held b)).core.isSome = _
      rw [rx_feed_core_isSome]; exact S.link
    · have := rx_feed_core_isSome ({ rx with held := b } : RefreshWorld) (.held b)
      rw [h, hc'] at this; cases this
    · rw [(rx_feed_fields _ _).2.1]; exact hcore s' h
    · rw [(rx_feed_fields _ _).2.1] at h; exact hq' h e he

/-- A world whose machine takes one input other than the launch and the hold, the rest of the world as before (the
inbox and the requests may shrink): `RxSafe` stays. -/
theorem rxSafe_fed {main main' : World} {rx rx0 : RefreshWorld} (S : RxSafe { main, rx }) (x : Input)
    (hlink : (main'.core.isSome && main'.store.state.isSome) = (main.core.isSome && main.store.state.isSome))
    (hc : rx0.core = rx.core) (hh : rx0.held = rx.held) (he : rx0.effects = rx.effects)
    (hoff : rx.core = none → rx0.requests = [] ∧ rx0.inbox = [] ∧ rx0.timers = [])
    (hl : ∀ h, x ≠ .launched h) (hho : ∀ on, x ≠ .held on) : RxSafe { main := main', rx := rx0.feed x } := by
  rcases Option.eq_none_or_eq_some rx.core with hn | ⟨s, hs⟩
  · rw [rx_feed_none (hc.trans hn)]
    obtain ⟨h1, _⟩ := S.off hn
    obtain ⟨h2, h3, h4⟩ := hoff hn
    exact ⟨(by simp only; rw [hc, hlink]; exact S.link), (fun _ => ⟨he.trans h1, h2, h3, h4⟩),
      (fun s h => by simp only at h; rw [hc, hn] at h; cases h), fun _ e hm => by rw [he, h1] at hm; cases hm⟩
  · have hs0 : rx0.core = some s := hc.trans hs
    obtain ⟨hr0, hl0, hh0⟩ := S.core s hs
    obtain ⟨hcore, hq⟩ := rxSafe_feed hs0 hr0 hl0 x rx0.held
      (by rw [step_held s x hl hho, hh]; exact hh0) (fun h e hm => S.heldQuiet (hh ▸ h) e (he ▸ hm))
    obtain ⟨_, hfh, _⟩ := rx_feed_fields rx0 x
    refine ⟨(by simp only; rw [rx_feed_core_isSome, hc, hlink]; exact S.link), fun h => ?_, fun s' h => ?_,
      fun h e hm => ?_⟩
    · have h' : (rx0.feed x).core = none := h
      have := rx_feed_core_isSome rx0 x; rw [h', hs0] at this; cases this
    · rw [hfh]; exact hcore s' h
    · rw [hfh] at h; exact hq h e hm

theorem RxSafe.rxNext {main : World} {rx rx' : RefreshWorld} (S : RxSafe { main, rx }) {c : RxChoice}
    (h : rx.next c = some rx') : RxSafe { main, rx := rx' } := by
  have hlink : rx'.core.isSome = rx.core.isSome := rx_next_core_isSome h
  -- the moves that feed nothing
  have plain : ∀ rx' : RefreshWorld, rx'.core = rx.core → rx'.held = rx.held →
      (rx.core = none → rx'.effects = [] ∧ rx'.requests = [] ∧ rx'.inbox = [] ∧ rx'.timers = []) →
      (∀ e ∈ rx'.effects, e ∈ rx.effects) → RxSafe { main, rx := rx' } := by
    intro rx' hc hh hoff he
    refine ⟨(by simp only; rw [hc]; exact S.link), fun h => hoff (hc ▸ h), fun s h => ?_, fun h e hm => ?_⟩
    · rw [hh]; exact S.core s (hc ▸ h)
    · exact S.heldQuiet (hh ▸ h) e (he e hm)
  have fed : ∀ (rx0 : RefreshWorld) (x : Input), rx0.core = rx.core → rx0.held = rx.held → rx0.effects = rx.effects →
      (∀ h, x ≠ .launched h) → (∀ on, x ≠ .held on) → rx.core.isSome = true →
      (rx.core = none → rx0.requests = [] ∧ rx0.inbox = [] ∧ rx0.timers = []) →
      RxSafe { main, rx := rx0.feed x } := fun rx0 x hc hh he hl hho _ hoff =>
    rxSafe_fed S x rfl hc hh he hoff hl hho
  cases c with
  | perform i =>
    simp only [RefreshWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨e, he, rfl⟩ := h
    obtain ⟨h1, h2, h3, _⟩ := rx_performEffect_fields { rx with effects := rx.effects.eraseIdx i } e
    refine plain _ h1 h3 (fun hn => ?_) (fun e' hm => ?_)
    · have := (S.off hn).1; rw [this] at he; simp at he
    · rw [h2] at hm; exact List.mem_of_mem_eraseIdx hm
  | answer i | fail i =>
    simp only [RefreshWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    refine plain _ rfl rfl (fun hn => ?_) (fun e hm => hm)
    have := (S.off hn).2.1; rw [this] at hr; simp at hr
  | fire i =>
    simp only [RefreshWorld.next, Option.map_eq_some_iff] at h
    obtain ⟨r, hr, rfl⟩ := h
    refine plain _ rfl rfl (fun hn => ?_) (fun e hm => hm)
    have := (S.off hn).2.2.2; rw [this] at hr; simp at hr
  | deliver i =>
    simp only [RefreshWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨m, _, rfl⟩ := h
      cases m with
      | answered t e v =>
        exact fed _ _ rfl rfl rfl (fun _ h => by cases h) (fun _ h => by cases h) hsome (fun hn => by simp [hn] at hsome)
      | failed t =>
        exact fed _ _ rfl rfl rfl (fun _ h => by cases h) (fun _ h => by cases h) hsome (fun hn => by simp [hn] at hsome)
      | timerFired t =>
        obtain ⟨es, he⟩ := rx_oweTimed_eq { rx with inbox := rx.inbox.eraseIdx i } t
        simp only [RefreshWorld.deliverMsg, he]
        exact fed _ _ rfl rfl rfl (fun _ h => by cases h) (fun _ h => by cases h) hsome (fun hn => by simp [hn] at hsome)
    · cases h
  | serverChange e sig =>
    simp only [RefreshWorld.next] at h
    split at h <;> (simp only [Option.some.injEq] at h; subst h)
    · refine plain _ rfl rfl (fun hn => ?_) (fun e hm => hm)
      obtain ⟨h1, h2, h3, h4⟩ := S.off hn; exact ⟨h1, h2, h3, h4⟩
    · refine plain _ rfl rfl (fun hn => ?_) (fun e hm => hm)
      obtain ⟨h1, h2, h3, h4⟩ := S.off hn; exact ⟨h1, h2, h3, h4⟩
  | deliverPush i =>
    simp only [RefreshWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨e, _, rfl⟩ := h
      exact fed _ _ rfl rfl rfl (fun _ h => by cases h) (fun _ h => by cases h) hsome (fun hn => by simp [hn] at hsome)
    · cases h
  | refreshRequested e =>
    simp only [RefreshWorld.next] at h
    split at h
    · rename_i hsome
      simp only [Option.some.injEq] at h; subst h
      exact fed _ _ rfl rfl rfl (fun _ h => by cases h) (fun _ h => by cases h) hsome (fun hn => by simp [hn] at hsome)
    · cases h
  | hold =>
    simp only [RefreshWorld.next] at h
    split at h
    · cases h
    · rename_i hpend
      simp only [Option.some.injEq] at h; subst h
      refine rxSafe_held S true (fun _ e he => ?_)
      simp only [RefreshWorld.sendPending, List.any_eq_true, not_exists, not_and, Bool.not_eq_true] at hpend
      exact hpend e he
  | release =>
    simp only [RefreshWorld.next, Option.some.injEq] at h; subst h
    exact rxSafe_held S false (fun h => by cases h)

/-- The machine starts (a launch, a first launch's commit) where none ran: launched, held as the host says, and while held
it sends nothing. -/
theorem RxSafe.launchedOf {main main' : World} {rx : RefreshWorld} (S : RxSafe { main, rx }) (hn : rx.core = none)
    (hlink : (main'.core.isSome && main'.store.state.isSome) = true) : RxSafe { main := main', rx := rx.launched } := by
  obtain ⟨h1, _, _, _⟩ := S.off hn
  have hc : ({ rx with core := some Refresh.initial, entries := rx.entries.map RxEntryWorld.trigger } : RefreshWorld).core
      = some Refresh.initial := rfl
  unfold RefreshWorld.launched
  rw [rx_feed_some hc]
  refine ⟨?_, (fun h => by cases h), fun s h => ?_, fun h e he => ?_⟩
  · simp only [Option.isSome_some]; exact hlink.symm
  · simp only [Option.some.injEq] at h; subst h
    exact ⟨.step _ .initial, step_launched_launched _ _, step_launched_held _ _⟩
  · have h1' : rx.effects = [] := h1
    simp only [h1', List.nil_append] at he
    have := rx_held_sends_nothing Refresh.initial (.launched rx.held) (by rw [step_launched_held]; exact h) e
      (Array.mem_def.mpr he)
    simpa using this

/-- Every M3 step keeps `RxSafe`, with the refresh world following it. -/
theorem RxSafe.mainNext {main : World} {rx : RefreshWorld} (S : RxSafe { main, rx }) (inv : Proofs.Inv main)
    {c : Choice} {m : World} (hm : main.next c = some m) : RxSafe { main := m, rx := rx.afterMain main c } := by
  by_cases hk : c = .kill
  · subst hk
    simp only [World.next] at hm
    split at hm
    · cases hm
      exact ⟨by simp [RefreshWorld.afterMain, RefreshWorld.killed, World.killed], fun _ => ⟨rfl, rfl, rfl, rfl⟩,
        (fun s h => by cases h), fun _ e he => by cases he⟩
    · cases hm
  by_cases hl : c = .launch
  · subst hl
    simp only [World.next] at hm
    split at hm
    · rename_i hnone
      cases hm
      have hcn : rx.core = none := by
        have := S.link; simp only at this; rw [Option.isNone_iff_eq_none.mp hnone] at this; simpa using this
      by_cases hst : main.store.state.isSome = true
      · simp only [RefreshWorld.afterMain, hst, ite_true]
        exact S.launchedOf hcn (by simp [launched_core_isSome, Proofs.launched_store, hst])
      · simp only [RefreshWorld.afterMain, hst, Bool.false_eq_true, ite_false]
        exact ⟨by simp only; rw [hcn]; simp [Proofs.launched_store, hst], S.off, S.core, S.heldQuiet⟩
    · cases hm
  by_cases hf : ∃ i, c = .commitFirstLaunch i
  · obtain ⟨i, rfl⟩ := hf
    obtain ⟨hx, hwr, hskip⟩ := commitFirstLaunch_state hm
    have hcore' := commitFirstLaunch_core hm
    by_cases hn : main.store.state = none
    · have hcm : main.core.isSome = true := by
        cases hco : main.core with
        | some _ => rfl
        | none => have := (inv.resets.firstIdle hco).2; rw [this] at hx; simp at hx
      have hcn : rx.core = none := by have := S.link; simp only at this; rw [hn] at this; simpa using this
      simp only [RefreshWorld.afterMain, hx, hn, Option.isNone_none, Bool.and_self, ite_true]
      exact S.launchedOf hcn (by simp [hcore', hcm, hwr hn])
    · have hafter : rx.afterMain main (.commitFirstLaunch i) = rx := by simp [RefreshWorld.afterMain, hn]
      rw [hafter]
      exact ⟨by simp only; rw [hcore', hskip hn]; exact S.link, S.off, S.core, S.heldQuiet⟩
  have hlink := next_link inv hm hk hl (fun i h => hf ⟨i, h⟩)
  rcases afterMain_cases rx main c with h | h | h | ⟨_, h⟩ | ⟨i, _, h⟩ | h
  · exact absurd h hk
  · exact absurd h hl
  · exact absurd h hf
  · rw [h]; unfold RefreshWorld.sessionReset
    exact rxSafe_fed S .sessionReset hlink rfl rfl rfl (fun hn => (S.off hn).2) (fun _ h => by cases h)
      (fun _ h => by cases h)
  · rw [h]; exact ⟨by simp only; rw [hlink]; exact S.link, S.off, S.core, S.heldQuiet⟩
  · rw [h]; exact ⟨by simp only; rw [hlink]; exact S.link, S.off, S.core, S.heldQuiet⟩

theorem RxSafe.step {w w' : RXWorld} (S : RxSafe w) (inv : Proofs.Inv w.main) (hs : RXStep w w') : RxSafe w' := by
  obtain ⟨c, hc⟩ := hs
  cases c with
  | main c =>
    simp only [RXWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨m, hm, rfl⟩ := hc
    exact RxSafe.mainNext S inv hm
  | rx c =>
    simp only [RXWorld.next, Option.map_eq_some_iff] at hc
    obtain ⟨rx', hrx, rfl⟩ := hc
    exact RxSafe.rxNext S hrx

theorem rxSafe_initial (main : World) (hc : main.core = none) : RxSafe { main, rx := RefreshWorld.start } :=
  ⟨by simp [RefreshWorld.start, hc], fun _ => ⟨rfl, rfl, rfl, rfl⟩, (fun s h => by cases h), fun _ e he => by cases he⟩

theorem rxSafe_always {w : RXWorld} (h : RXReachable w) : RxSafe w := by
  induction h with
  | initial shape baseDate limits policy ptsTotalLimit => exact rxSafe_initial _ rfl
  | fresh shape baseDate limits policy ptsTotalLimit resetPage => exact rxSafe_initial _ rfl
  | step hr hs ih => exact ih.step (Proofs.inv_of_reachable (rx_main_reachable hr)) hs

/-! ### The theorems -/

/-- While held, no send is pending: the machine sends nothing while held, and a hold finds the earlier sends performed. -/
theorem rx_held_nothing_pending {w : RXWorld} (h : RXReachable w) (hh : w.rx.held = true) :
    ∀ e ∈ w.rx.effects, e.isSend = false :=
  (rxSafe_always h).heldQuiet hh

/-- While held, a `perform` issues no request: no background entry is sent while the hold is on. -/
theorem rx_held_sends_subset {w w' : RXWorld} (h : RXReachable w) (hh : w.rx.held = true) {i : Nat}
    (hn : w.next (.rx (.perform i)) = some w') : w'.rx.requests = w.rx.requests := by
  simp only [RXWorld.next, RefreshWorld.next, Option.map_map, Option.map_eq_some_iff] at hn
  obtain ⟨e, he, rfl⟩ := hn
  have hs := rx_held_nothing_pending h hh e (List.mem_of_getElem? he)
  cases e with
  | send t entry b => simp [Effect.isSend] at hs
  | startTimer t ms => rfl

/-- In every reachable world the machine's state has at most `cap` (4) requests in flight within their lease, at most one
request per entry, their tokens distinct. -/
theorem rx_slots_reachable {w : RXWorld} (h : RXReachable w) : ∀ s, w.rx.core = some s → s.slotsOk :=
  fun s hs => rx_slots_always ((rxSafe_always h).core s hs).1

/-- The machine has not started while the store has no state (M8a), as every domain's. -/
theorem rx_silent_before_state {w : RXWorld} (h : RXReachable w) : w.main.store.state = none → w.rx.core = none := by
  intro hn; have := (rxSafe_always h).link; rw [hn] at this; simpa using this

end Model
