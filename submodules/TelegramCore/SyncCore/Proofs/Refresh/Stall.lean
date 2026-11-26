import Proofs.Refresh.Liveness

/-!
Requests that never end starve no due entry (launch sync time, Part 4e; nothing trails, no hypothesis beyond
reachability):

- `rx_due_sent_unanswered`: from every reachable world, an entry the machine holds due and without a request in flight is
  sent, its request in the world's requests, by stall moves alone (`RxChoice.stalls`: effects performed, timers fired,
  the release, fired timers taken), which answer no request, fail none and leave the M3 world as it was. So the requests
  in flight may all stay unanswered for ever (a 500 or a flood wait the network layer retries by itself) and the entry
  still goes. An entry whose own request never ends is not sent again: one request per entry, as before.

The run: the release; then, while the entry waits, the machine is idle (`idle_always`), so `cap` requests are within
their lease; one of them has its lease on its way (`RxOn.leases`), which the run performs, fires and delivers. The lease
expires its request (`rx_expiry_progress`), and the slot it frees goes to the waiting entry or to another due one before
it in `Entry.all`, lowering the due marks; so after at most `Entry.all.length` expiries the entry is sent, and the run
performs its send.
-/

namespace SyncCore.Refresh

/-- An `Ok` state's entries are `Entry.all`'s, each by name. -/
theorem State.Ok.entries_of {s : State} (hs : s.Ok) : s.entries = Entry.all.map s.of := by
  rw [← hs.entries, List.map_map]
  conv => lhs; rw [← List.map_id s.entries]
  exact List.map_congr_left fun x hx => (hs.of_eq hx).symm

/-- What `cap` counts, by name. -/
theorem State.Ok.active_eq {s : State} (hs : s.Ok) :
    s.active = (Entry.all.filter fun e => (s.of e).inFlight.isSome && !(s.of e).expired).length := by
  unfold State.active
  rw [hs.entries_of, List.filter_map, List.length_map]
  rfl

/-- A lease fired on a released, launched machine whose entry `e` waits due and idle (Part 4e): the request it names stops
counting toward `cap`, so `start` sends `e`, or sends another due entry, lowering the due marks with `e` still waiting. -/
theorem rx_expiry_progress {s : State} (hs : s.Ok) (hh : s.held = false) (hl : s.launched = true) {e : Entry}
    (hd : (s.of e).due = true) (hf : (s.of e).inFlight = none) {x : Entry} {t : Token}
    (hx : (s.of x).inFlight = some t) (hxe : (s.of x).expired = false) :
    (∃ t' b, ((s.step (.timerFired t)).state.of e).inFlight = some t' ∧
        Effect.send t' e b ∈ (s.step (.timerFired t)).effects.toList) ∨
      (((s.step (.timerFired t)).state.of e).due = true ∧ ((s.step (.timerFired t)).state.of e).inFlight = none ∧
        (Entry.all.filter fun e => ((s.step (.timerFired t)).state.of e).due).length <
          (Entry.all.filter fun e => (s.of e).due).length) := by
  -- no timer runs under a request's token: the firing is the lease's
  have htimed : s.timed? t = none := by
    cases h : s.timed? t with
    | none => rfl
    | some e0 => exact absurd hx (hs.apart_of ((hs.timed?_iff t e0).mp h))
  have hexp : s.expiring? t = some x := (hs.expiring?_iff t x).mpr ⟨hx, hxe⟩
  have hstep : s.step (.timerFired t) = (s.update x fun y => { y with expired := true }).start := by
    simp only [State.step, htimed, hexp]
  have hok1 := hs.expire hexp
  have hof1 := hs.of_update x (fun y => { y with expired := true }) (fun _ => rfl)
  have hxne : e ≠ x := by intro h; subst h; rw [hf] at hx; cases hx
  have he1 : (s.update x fun y => { y with expired := true }).of e = s.of e := by rw [hof1, ite_eq_right hxne]
  -- the expiry frees a slot
  have hlt1 : (s.update x fun y => { y with expired := true }).active < cap := by
    rw [hok1.active_eq]
    refine Nat.lt_of_lt_of_le (Model.filter_len_lt Entry.all (p := fun e => (s.of e).inFlight.isSome && !(s.of e).expired)
      (fun e' h' => ?_) (Entry.mem_all x) (by simp [hx, hxe]) (by rw [hof1, ite_eq_left rfl]; simp)) ?_
    · rw [hof1] at h'
      split at h'
      · simp at h'
      · exact h'
    · rw [← hs.active_eq]; exact hs.cap
  have I := start_spec hok1
  have hdue := Model.rx_due_step hs (.timerFired t) (fun e' h => by simp only [Input.triggers, htimed] at h; cases h)
  rw [hstep] at hdue ⊢
  rcases I.sent e with hsame | ⟨_, _, t', h3, ⟨b, hb⟩, _⟩
  · -- `e` not sent: still waiting, so `start` sent another entry
    right
    have hd' : ((s.update x fun y => { y with expired := true }).start.state.of e).due = true := by
      rw [hsame, he1]; exact hd
    have hf' : ((s.update x fun y => { y with expired := true }).start.state.of e).inFlight = none := by
      rw [hsame, he1]; exact hf
    refine ⟨hd', hf', hdue.2 ?_⟩
    have hheld : (s.update x fun y => { y with expired := true }).start.state.held = false := by
      rw [start_held]; exact hh
    have hlaunched : (s.update x fun y => { y with expired := true }).start.state.launched = true := by
      rw [start_launched]; exact hl
    rcases start_idle hok1 hheld hlaunched _ (I.ok.of_mem e) hd' with hfl | hcap
    · rw [hf'] at hfl; cases hfl
    · refine Classical.byContradiction fun hno => ?_
      have hall : ∀ e', (s.update x fun y => { y with expired := true }).start.state.of e' =
          (s.update x fun y => { y with expired := true }).of e' := by
        intro e'
        rcases I.sent e' with h | ⟨_, _, t'', _, ⟨b'', hb''⟩, _⟩
        · exact h
        · exact absurd ⟨t'', e', b'', hb''⟩ hno
      have hsameA : (s.update x fun y => { y with expired := true }).start.state.active =
          (s.update x fun y => { y with expired := true }).active := by
        rw [I.ok.active_eq, hok1.active_eq]; simp only [hall]
      omega
  · left
    exact ⟨t', b, by rw [h3], hb⟩

end SyncCore.Refresh

namespace Model

open SyncCore SyncCore.Refresh

/-! ### Stall runs -/

theorem RXStallRun.trans {a b c : RXWorld} (r1 : RXStallRun a b) (r2 : RXStallRun b c) : RXStallRun a c := by
  induction r1 with
  | refl => exact r2
  | step c hc hn _ ih => exact .step c hc hn (ih r2)

theorem RXStallRun.reachable {w w' : RXWorld} (h : RXReachable w) (r : RXStallRun w w') : RXReachable w' := by
  induction r with
  | refl => exact h
  | step c _ hn _ ih => exact ih (.step h (.next _ hn))

/-- A stall run leaves the M3 world as it was. -/
theorem RXStallRun.main {w w' : RXWorld} (r : RXStallRun w w') : w'.main = w.main := by
  induction r with
  | refl => rfl
  | step c _ hn _ ih => rw [ih, rx_step_main hn]

theorem RxChoice.stalls_quiescent {rx : RefreshWorld} {c : RxChoice} (h : c.stalls rx = true) : c.quiescent = true := by
  cases c <;> first | rfl | (simp [RxChoice.stalls] at h)

/-- Every stall run is a quiescent run. -/
theorem RXStallRun.quiescent {w w' : RXWorld} (r : RXStallRun w w') : RXQuiescentRun w w' := by
  induction r with
  | refl => exact .refl _
  | step c hc hn _ ih => exact .step (.rx c (RxChoice.stalls_quiescent hc) hn) ih

theorem rx_stall1 {W : RXWorld} {c : RxChoice} (hc : c.stalls W.rx = true) {rx' : RefreshWorld}
    (hn : W.rx.next c = some rx') : RXStallRun W { W with rx := rx' } :=
  .step c hc (by simp [RXWorld.next, hn]) (.refl _)

/-- A lease on its way reaches the inbox by stall moves the machine hears nothing of: its effect performed, its timer
fired. -/
theorem rx_lease_to_inbox {W : RXWorld} {T : Token} (hw : RxOnWay W.rx T) :
    ∃ W', RXStallRun W W' ∧ W'.main = W.main ∧ W'.rx.core = W.rx.core ∧ W'.rx.held = W.rx.held ∧
      RxMsg.timerFired T ∈ W'.rx.inbox := by
  -- a timer in the world's list fires
  have fire : ∀ W : RXWorld, T ∈ W.rx.timers → ∃ W', RXStallRun W W' ∧ W'.main = W.main ∧ W'.rx.core = W.rx.core ∧
      W'.rx.held = W.rx.held ∧ RxMsg.timerFired T ∈ W'.rx.inbox := by
    intro W hm
    obtain ⟨j, hj⟩ := List.mem_iff_getElem?.mp hm
    have hn : W.rx.next (.fire j) =
        some { W.rx with timers := W.rx.timers.eraseIdx j, inbox := W.rx.inbox ++ [.timerFired T] } := by
      simp [RefreshWorld.next, hj]
    exact ⟨_, rx_stall1 rfl hn, rfl, rfl, rfl, List.mem_append_right _ (List.mem_singleton_self _)⟩
  rcases hw with ⟨ms, hm⟩ | hm | hm
  · -- its effect performed: the timer in the world's list
    obtain ⟨i, hi⟩ := List.mem_iff_getElem?.mp hm
    have hn : W.rx.next (.perform i) =
        some ({ W.rx with effects := W.rx.effects.eraseIdx i }.performEffect (.startTimer T ms)) := by
      simp [RefreshWorld.next, hi]
    let rx1 : RefreshWorld := { W.rx with effects := W.rx.effects.eraseIdx i }.performEffect (.startTimer T ms)
    have hm1 : T ∈ rx1.timers := List.mem_append_right _ (List.mem_singleton_self _)
    obtain ⟨W2, r2, hm2, hc2, hh2, hin2⟩ := fire { W with rx := rx1 } hm1
    exact ⟨W2, (rx_stall1 rfl hn).trans r2, hm2, hc2, hh2, hin2⟩
  · exact fire W hm
  · exact ⟨W, .refl W, rfl, rfl, rfl, hm⟩

/-- A fired timer in the inbox taken: the machine steps on it, its effects appended to the world's. -/
theorem rx_take_fired {W : RXWorld} {s : State} (hc : W.rx.core = some s) {T : Token}
    (hm : RxMsg.timerFired T ∈ W.rx.inbox) :
    ∃ W', RXStallRun W W' ∧ W'.main = W.main ∧ W'.rx.core = some (s.step (.timerFired T)).state ∧
      W'.rx.held = W.rx.held ∧ ∀ eff ∈ (s.step (.timerFired T)).effects.toList, eff ∈ W'.rx.effects := by
  obtain ⟨k, hk⟩ := List.mem_iff_getElem?.mp hm
  have hsome : W.rx.core.isSome = true := by rw [hc]; rfl
  have hn : W.rx.next (.deliver k) =
      some ({ W.rx with inbox := W.rx.inbox.eraseIdx k }.deliverMsg (.timerFired T)) := by
    simp only [RefreshWorld.next, hsome, ite_true, hk, Option.map_some]
  have hst : (RxChoice.deliver k).stalls W.rx = true := by simp [RxChoice.stalls, hk]
  obtain ⟨hf1, hf2, _, _, _, _, hf7⟩ :=
    rx_oweTimed_fields ({ W.rx with inbox := W.rx.inbox.eraseIdx k } : RefreshWorld) T
  have hc0 : (({ W.rx with inbox := W.rx.inbox.eraseIdx k } : RefreshWorld).oweTimed T).core = some s := hf1.trans hc
  refine ⟨_, rx_stall1 hst hn, rfl, ?_, ?_, fun eff heff => ?_⟩
  · simp only [RefreshWorld.deliverMsg]; exact rx_feed_core hc0 _
  · simp only [RefreshWorld.deliverMsg]; rw [(rx_feed_fields _ _).2.1, hf7]
  · simp only [RefreshWorld.deliverMsg]; rw [rx_feed_some hc0]
    exact List.mem_append_right _ heff

/-- A send pending performed: its request in the world's requests, the machine as it was. -/
theorem rx_stall_finish {W : RXWorld} {s : State} (hc : W.rx.core = some s) {t : Token} {e : Entry} {b : Bool}
    (ht : (s.of e).inFlight = some t) (hb : Effect.send t e b ∈ W.rx.effects) :
    ∃ W', RXStallRun W W' ∧ W'.main = W.main ∧ ∃ s' t', W'.rx.core = some s' ∧ (s'.of e).inFlight = some t' ∧
      (t', e) ∈ W'.rx.requests := by
  obtain ⟨i, hi⟩ := List.mem_iff_getElem?.mp hb
  have hn : W.rx.next (.perform i) =
      some ({ W.rx with effects := W.rx.effects.eraseIdx i }.performEffect (.send t e b)) := by
    simp [RefreshWorld.next, hi]
  exact ⟨_, rx_stall1 rfl hn, rfl, s, t, hc, ht, List.mem_append_right _ (List.mem_singleton_self _)⟩

/-- While `e` waits due and idle on a released machine: one expiry after another, each lowering the due marks, until `e`
is sent and its send performed. -/
theorem rx_stall_loop {e : Entry} : ∀ n (W : RXWorld) (s : State), RXReachable W → W.rx.core = some s →
    s.held = false → (s.of e).due = true → (s.of e).inFlight = none →
    (Entry.all.filter fun e => (s.of e).due).length ≤ n →
    ∃ W', RXStallRun W W' ∧ W'.main = W.main ∧ ∃ s' t, W'.rx.core = some s' ∧ (s'.of e).inFlight = some t ∧
      (t, e) ∈ W'.rx.requests := by
  intro n
  induction n with
  | zero =>
    intro W s _ _ _ hd _ hn
    have : e ∈ Entry.all.filter fun e => (s.of e).due := List.mem_filter.mpr ⟨Entry.mem_all e, hd⟩
    have := List.length_pos_of_mem this
    omega
  | succ n ih =>
    intro W s h hc hh hd hf hn
    have I := rxInv_always h
    have O := I.on s hc
    obtain ⟨hr, hl, _⟩ := I.safe.core s hc
    have hok := hr.ok
    -- idle: `cap` requests within their lease
    have hcap : cap ≤ s.active := by
      rcases idle_always hr hh hl (s.of e) (hok.of_mem e) hd with h1 | h1
      · rw [hf] at h1; cases h1
      · exact h1
    obtain ⟨x, hxm⟩ : ∃ x, x ∈ Entry.all.filter fun e => (s.of e).inFlight.isSome && !(s.of e).expired := by
      refine List.exists_mem_of_length_pos ?_
      rw [← hok.active_eq]; unfold cap at hcap; omega
    have hxp := (List.mem_filter.mp hxm).2
    simp only [Bool.and_eq_true, Bool.not_eq_eq_eq_not, Bool.not_true] at hxp
    obtain ⟨t, ht⟩ := Option.isSome_iff_exists.mp hxp.1
    -- its lease, brought to the inbox and taken
    obtain ⟨W1, r1, hm1, hc1, hh1, hin1⟩ := rx_lease_to_inbox (O.leases x t ht hxp.2)
    obtain ⟨W2, r2, hm2, hc2, hh2, heff2⟩ := rx_take_fired (hc1.trans hc) hin1
    have r12 := r1.trans r2
    have h2 := r12.reachable h
    rcases rx_expiry_progress hok hh hl hd hf ht hxp.2 with ⟨t', b, ht', hb⟩ | ⟨hd', hf', hlt⟩
    · obtain ⟨W3, r3, hm3, rest⟩ := rx_stall_finish hc2 ht' (heff2 _ hb)
      exact ⟨W3, r12.trans r3, by rw [hm3, hm2, hm1], rest⟩
    · have hh' : (s.step (.timerFired t)).state.held = false := by
        rw [step_held s _ (fun _ h => by cases h) (fun _ h => by cases h)]; exact hh
      obtain ⟨W3, r3, hm3, rest⟩ := ih W2 _ h2 hc2 hh' hd' hf' (by omega)
      exact ⟨W3, r12.trans r3, by rw [hm3, hm2, hm1], rest⟩

/-! ### The theorem -/

/-- Requests that never end starve no due entry (Part 4e): from every reachable world, an entry the machine holds due and
without a request in flight is sent, its request in the world's requests, by stall moves alone (effects performed, timers
fired, the release, fired timers taken), which answer no request and fail none, the M3 world as it was. -/
theorem rx_due_sent_unanswered {w : RXWorld} (h : RXReachable w) {s : State} (hc : w.rx.core = some s) {e : Entry}
    (hd : (s.of e).due = true) (hf : (s.of e).inFlight = none) :
    ∃ w', RXStallRun w w' ∧ w'.main = w.main ∧ ∃ s' t, w'.rx.core = some s' ∧ (s'.of e).inFlight = some t ∧
      (t, e) ∈ w'.rx.requests := by
  have I := rxInv_always h
  obtain ⟨hr, _, _⟩ := I.safe.core s hc
  have hok := hr.ok
  -- the release
  have hn : w.rx.next .release = some (({ w.rx with held := false } : RefreshWorld).feed (.held false)) := rfl
  have hc0 : ({ w.rx with held := false } : RefreshWorld).core = some s := hc
  let W1 : RXWorld := { w with rx := ({ w.rx with held := false } : RefreshWorld).feed (.held false) }
  have r1 : RXStallRun w W1 := rx_stall1 rfl hn
  have hc1 : W1.rx.core = some (s.step (.held false)).state := rx_feed_core hc0 _
  have heff1 : ∀ eff ∈ (s.step (.held false)).effects.toList, eff ∈ W1.rx.effects := by
    intro eff heff
    show eff ∈ (({ w.rx with held := false } : RefreshWorld).feed (.held false)).effects
    rw [rx_feed_some hc0]; exact List.mem_append_right _ heff
  have h1 := r1.reachable h
  have T := step_trans hok (.held false)
  cases hf1 : ((s.step (.held false)).state.of e).inFlight with
  | some t =>
    -- sent at the release
    rcases T.flyNew e t hf1 with ⟨h0, _⟩ | ⟨b, hb⟩
    · rw [hf] at h0; cases h0
    · obtain ⟨W2, r2, hm2, rest⟩ := rx_stall_finish hc1 hf1 (heff1 _ hb)
      exact ⟨W2, r1.trans r2, by rw [hm2], rest⟩
  | none =>
    -- still waiting: the expiries
    have hd1 : ((s.step (.held false)).state.of e).due = true := by
      rcases T.progress e (.inl hd) with h' | ⟨t, h', _⟩
      · exact h'
      · rw [hf1] at h'; cases h'
    obtain ⟨W2, r2, hm2, rest⟩ := rx_stall_loop _ W1 _ h1 hc1 (step_held_on s false) hd1 hf1 (Nat.le_refl _)
    exact ⟨W2, r1.trans r2, by rw [hm2], rest⟩

end Model
