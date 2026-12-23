import SyncCore.Refresh.Step

/-!
The refresh machine as the proofs read it (launch sync time, Part 4a, Task 3; `SyncCore/Refresh/`):

- `rx_held_sends_nothing`: a step whose resulting state is held emits no `send`, whatever its input. The hold is the
  machine's own state, so this is a theorem of the step (Refs' `held_sends_subset` is weaker: its hold is the host's).
- `rx_slots_always`: in every state the machine reaches from `initial`, at most `cap` (4) requests are in flight within
  their lease (`State.active`; a request past its lease runs on and frees its slot, Part 4e), every request's token is
  distinct, at most one request per entry, and the entries are `Entry.all`'s, in order (`State.slotsOk`). It follows
  from `State.Ok`, which also keeps every token in flight or timed below `nextToken`, the timers' tokens distinct and
  apart from the requests' (a lease's timer runs under its request's token, so a timer's firing is never taken for a
  lease's), and `expired` only on a request in flight.
- `rx_step_noGiveUp`: a failure of a running request always starts that entry's retry timer, after
  `Account.retryDelay` of its failures: no failure ends an entry's refresh.

Machine lemmas the world's proofs read too: `start`'s fold (`startFold`), what it keeps (`start_held`, `start_launched`,
`start_timers`), what it emits (each send followed by its lease: `start_shape`), and `State.Idle`: unheld and launched,
no entry is due and idle while a slot is free (`idle_always`).
-/

namespace SyncCore.Refresh

/-! ### `start`'s fold -/

/-- The fold `State.start` runs over `Entry.all`. -/
def startFold (l : List Entry) (acc : Stepped) : Stepped :=
  l.foldl (fun acc entry => acc.andThen fun (s : State) => s.startOne entry) acc

theorem start_eq (s : State) :
    s.start = if s.held || !s.launched then Stepped.none s else startFold Entry.all (Stepped.none s) := rfl

theorem startFold_cons (e : Entry) (l : List Entry) (acc : Stepped) :
    startFold (e :: l) acc = startFold l (acc.andThen fun (s : State) => s.startOne e) := rfl

theorem startFold_state (P : State → Prop) (hP : ∀ e (s : State), P s → P (s.startOne e).state) :
    ∀ (l : List Entry) (acc : Stepped), P acc.state → P (startFold l acc).state
  | [], _, h => h
  | e :: l, acc, h => startFold_state P hP l _ (hP e acc.state h)

theorem startFold_effects (Q : Effect → Prop) (hQ : ∀ e (s : State), ∀ eff ∈ (s.startOne e).effects.toList, Q eff) :
    ∀ (l : List Entry) (acc : Stepped), ∀ eff ∈ (startFold l acc).effects.toList, eff ∈ acc.effects.toList ∨ Q eff
  | [], _, eff, h => .inl h
  | e :: l, acc, eff, h => by
    rw [startFold_cons] at h
    rcases startFold_effects Q hQ l _ eff h with h | h
    · simp only [Stepped.andThen, Array.toList_append, List.mem_append] at h
      rcases h with h | h
      · exact .inl h
      · exact .inr (hQ e _ eff h)
    · exact .inr h

/-- A state property every `startOne` keeps holds of `start`'s result. -/
theorem start_state (P : State → Prop) (hP : ∀ e (s : State), P s → P (s.startOne e).state) (s : State) (hs : P s) :
    P s.start.state := by
  rw [start_eq]
  split
  · exact hs
  · exact startFold_state P hP _ _ hs

theorem start_effects (Q : Effect → Prop) (hQ : ∀ e (s : State), ∀ eff ∈ (s.startOne e).effects.toList, Q eff) (s : State) :
    ∀ eff ∈ s.start.effects.toList, Q eff := by
  rw [start_eq]
  split
  · intro eff h; simp [Stepped.none] at h
  · intro eff h
    rcases startFold_effects Q hQ _ _ eff h with h | h
    · simp [Stepped.none] at h
    · exact h

theorem startOne_cases (s : State) (e : Entry) :
    s.startOne e = Stepped.none s ∨
      ∃ x ∈ s.entries, x.entry = e ∧ x.due = true ∧ x.inFlight = none ∧ s.active < cap ∧
        s.startOne e = { state := { s.update e (fun x => { x with due := false, inFlight := some ⟨s.nextToken⟩ })
                                    with nextToken := s.nextToken + 1 },
                         effects := #[.send ⟨s.nextToken⟩ e e.rule.sendsHash, .startTimer ⟨s.nextToken⟩ leaseMillis] } := by
  unfold State.startOne
  split
  · rename_i x hx
    split
    · rename_i hc
      simp only [Bool.and_eq_true, Option.isNone_iff_eq_none, decide_eq_true_eq] at hc
      have hm := List.mem_of_find?_eq_some hx
      have he := List.find?_some hx
      simp only [beq_iff_eq] at he
      exact .inr ⟨x, hm, he, hc.1.1, hc.1.2, hc.2, rfl⟩
    · exact .inl rfl
  · exact .inl rfl

/-- A send and its lease: a timer of `leaseMillis` under the send's token. -/
def leasePair (p : Token × Entry × Bool) : List Effect := [.send p.1 p.2.1 p.2.2, .startTimer p.1 leaseMillis]

theorem mem_leasePairs {L : List (Token × Entry × Bool)} {eff : Effect} (h : eff ∈ L.flatMap leasePair) :
    ∃ p ∈ L, eff = .send p.1 p.2.1 p.2.2 ∨ eff = .startTimer p.1 leaseMillis := by
  obtain ⟨p, hp, hm⟩ := List.mem_flatMap.mp h
  simp only [leasePair, List.mem_cons, List.not_mem_nil, or_false] at hm
  exact ⟨p, hp, hm⟩

/-- `startOne` emits only its entry's send and the send's lease. -/
theorem startOne_effects (s : State) (e : Entry) : ∀ eff ∈ (s.startOne e).effects.toList,
    eff.isSend = true ∨ ∃ t, eff = .startTimer t leaseMillis ∧ ∃ b, Effect.send t e b ∈ (s.startOne e).effects.toList := by
  intro eff h
  rcases startOne_cases s e with hc | ⟨_, _, _, _, _, _, hc⟩ <;> rw [hc] at h ⊢
  · simp [Stepped.none] at h
  · simp only [List.mem_cons, List.not_mem_nil, or_false] at h
    rcases h with rfl | rfl
    · exact .inl rfl
    · exact .inr ⟨_, rfl, e.rule.sendsHash, by simp⟩

/-- `startOne` emits nothing, or its entry's send and the send's lease. -/
theorem startOne_shape (s : State) (e : Entry) :
    (s.startOne e).effects.toList = [] ∨ ∃ t b, (s.startOne e).effects.toList = leasePair (t, e, b) := by
  rcases startOne_cases s e with hc | ⟨_, _, _, _, _, _, hc⟩ <;> rw [hc]
  · exact .inl rfl
  · exact .inr ⟨_, _, rfl⟩

theorem startFold_shape : ∀ (l : List Entry) (acc : Stepped) (L : List (Token × Entry × Bool)),
    acc.effects.toList = L.flatMap leasePair →
      ∃ L' : List (Token × Entry × Bool), (startFold l acc).effects.toList = L'.flatMap leasePair
  | [], _, L, h => ⟨L, h⟩
  | e :: l, acc, L, h => by
    rw [startFold_cons]
    have hef : (acc.andThen fun (s : State) => s.startOne e).effects.toList =
        acc.effects.toList ++ (acc.state.startOne e).effects.toList := by
      simp only [Stepped.andThen, Array.toList_append]
    rcases startOne_shape acc.state e with h1 | ⟨t, b, h1⟩
    · exact startFold_shape l _ L (by rw [hef, h1, h, List.append_nil])
    · exact startFold_shape l _ (L ++ [(t, e, b)]) (by rw [hef, h1, h, List.flatMap_append]; simp [leasePair])

/-- `start` emits each of its sends followed by its lease. -/
theorem start_shape (s : State) : ∃ L : List (Token × Entry × Bool), s.start.effects.toList = L.flatMap leasePair := by
  rw [start_eq]
  split
  · exact ⟨[], rfl⟩
  · exact startFold_shape _ _ [] rfl

/-- `start` emits only sends and their leases. -/
theorem start_sends (s : State) : ∀ eff ∈ s.start.effects.toList,
    eff.isSend = true ∨ ∃ t, eff = .startTimer t leaseMillis ∧ ∃ e b, Effect.send t e b ∈ s.start.effects.toList := by
  intro eff h
  obtain ⟨L, hL⟩ := start_shape s
  rw [hL] at h ⊢
  obtain ⟨p, hp, h | h⟩ := mem_leasePairs h <;> subst h
  · exact .inl rfl
  · exact .inr ⟨_, rfl, p.2.1, p.2.2, List.mem_flatMap.mpr ⟨p, hp, by simp [leasePair]⟩⟩

theorem startOne_held (s : State) (e : Entry) : (s.startOne e).state.held = s.held := by
  rcases startOne_cases s e with hc | ⟨_, _, _, _, _, _, hc⟩ <;> rw [hc] <;> rfl

theorem startOne_launched (s : State) (e : Entry) : (s.startOne e).state.launched = s.launched := by
  rcases startOne_cases s e with hc | ⟨_, _, _, _, _, _, hc⟩ <;> rw [hc] <;> rfl

theorem start_held (s : State) : s.start.state.held = s.held :=
  start_state (fun s' => s'.held = s.held) (fun e s' h => by rw [startOne_held]; exact h) s rfl

theorem start_launched (s : State) : s.start.state.launched = s.launched :=
  start_state (fun s' => s'.launched = s.launched) (fun e s' h => by rw [startOne_launched]; exact h) s rfl

/-- `start` while held (or before the launch) does nothing. -/
theorem start_of_held (s : State) (h : s.held = true) : s.start = Stepped.none s := by
  rw [start_eq]; simp [h]

/-- Each entry's name and timer, as `startOne` keeps them. -/
def State.timerView (s : State) : List (Entry × Option Token) := s.entries.map fun x => (x.entry, x.timer)

theorem update_timerView (s : State) (e : Entry) (f : EntryState → EntryState)
    (hf : ∀ x, (f x).entry = x.entry ∧ (f x).timer = x.timer) : (s.update e f).timerView = s.timerView := by
  simp only [State.timerView, State.update, List.map_map]
  congr 1; funext x; simp only [Function.comp]; split
  · rw [(hf x).1, (hf x).2]
  · rfl

theorem startOne_timerView (s : State) (e : Entry) : (s.startOne e).state.timerView = s.timerView := by
  rcases startOne_cases s e with hc | ⟨_, _, _, _, _, _, hc⟩ <;> rw [hc]
  · rfl
  · exact update_timerView s e _ (fun _ => ⟨rfl, rfl⟩)

theorem start_timerView (s : State) : s.start.state.timerView = s.timerView :=
  start_state (fun s' => s'.timerView = s.timerView) (fun e s' h => by rw [startOne_timerView]; exact h) s rfl

theorem timed?_eq (s : State) (t : Token) :
    s.timed? t = (s.timerView.find? (·.2 == some t)).map (·.1) := by
  simp only [State.timed?, State.timerView, List.find?_map, Option.map_map]
  rfl

theorem start_timed? (s : State) (t : Token) : s.start.state.timed? t = s.timed? t := by
  rw [timed?_eq, timed?_eq, start_timerView]

/-! ### Nothing is sent while held -/

theorem andThen_start_held (st : Stepped) (h : (st.andThen State.start).state.held = true) :
    (st.andThen State.start).effects = st.effects := by
  have hh : st.state.held = true := by
    have := start_held st.state; simp only [Stepped.andThen] at h; rw [this] at h; exact h
  simp only [Stepped.andThen, start_of_held _ hh, Stepped.none, Array.append_empty]

theorem start_held_effects (s : State) (h : s.start.state.held = true) : s.start.effects = #[] := by
  rw [start_held] at h; rw [start_of_held _ h]; rfl

theorem startTimer_effects (s : State) (e : Entry) (ms : Nat) :
    (s.startTimer e ms).effects = #[.startTimer ⟨s.nextToken⟩ ms] := rfl

/-- A step whose resulting state is held emits no `send`: a `held true` input, and every input while held. -/
theorem rx_held_sends_nothing (s : State) (x : Input) (h : (s.step x).state.held = true) :
    ∀ e ∈ (s.step x).effects, ¬ e.isSend := by
  have none_ok : ∀ s' : State, ∀ e ∈ (Stepped.none s').effects, ¬ e.isSend := by
    intro s' e he; simp [Stepped.none] at he
  have start_ok : ∀ s' : State, s'.start.state.held = true → ∀ e ∈ s'.start.effects, ¬ e.isSend := by
    intro s' hh e he; rw [start_held_effects s' hh] at he; simp at he
  cases x with
  | launched held => exact start_ok _ h
  | due entry => exact start_ok _ h
  | sessionReset => exact start_ok _ h
  | held on => exact start_ok _ h
  | answered t next =>
    cases hr : s.running? t with
    | none => simp only [State.step, hr] at h ⊢; exact none_ok s
    | some entry =>
      simp only [State.step, hr] at h ⊢
      cases hn : next <|> entry.rule.period with
      | some millis =>
        simp only [hn] at h ⊢
        rw [andThen_start_held _ h, startTimer_effects]
        intro e he; simp at he; subst he; simp [Effect.isSend]
      | none =>
        simp only [hn] at h ⊢
        rw [andThen_start_held _ h]; exact none_ok _
  | failed t =>
    cases hr : s.running? t with
    | none => simp only [State.step, hr] at h ⊢; exact none_ok s
    | some entry =>
      simp only [State.step, hr] at h ⊢
      rw [andThen_start_held _ h, startTimer_effects]
      intro e he; simp at he; subst he; simp [Effect.isSend]
  | timerFired t =>
    cases hr : s.timed? t with
    | none =>
      cases hx : s.expiring? t with
      | none => simp only [State.step, hr, hx] at h ⊢; exact none_ok s
      | some entry =>
        simp only [State.step, hr, hx] at h ⊢
        exact start_ok _ h
    | some entry =>
      simp only [State.step, hr] at h ⊢
      exact start_ok _ h

/-! ### At most `cap` in flight within their lease, one per entry, distinct tokens -/

/-- The tokens of the requests in flight. -/
def State.flying (s : State) : List Token := s.entries.filterMap (·.inFlight)

/-- At most `cap` requests in flight within their lease (past it a request runs on, outside the cap), every request's
token distinct, at most one request per entry, and the entries `Entry.all`'s, in order. -/
def State.slotsOk (s : State) : Prop :=
  s.active ≤ cap ∧ s.flying.Nodup ∧
    (∀ e : Entry, (s.entries.filter fun x => x.entry == e && x.inFlight.isSome).length ≤ 1) ∧
    s.entries.map (·.entry) = Entry.all

/-- The machine's invariant: `slotsOk`'s parts, the timers' tokens distinct and apart from the requests' (a lease's timer
runs under its request's token, so no timer's firing is taken for a lease's), every token in flight or timed below
`nextToken`, and `expired` only on a request in flight. -/
structure State.Ok (s : State) : Prop where
  entries : s.entries.map (·.entry) = Entry.all
  cap : s.active ≤ cap
  tokens : s.entries.Pairwise fun a b => ∀ t, a.inFlight = some t → b.inFlight ≠ some t
  timers : s.entries.Pairwise fun a b => ∀ t, a.timer = some t → b.timer ≠ some t
  fresh : ∀ x ∈ s.entries, ∀ t, x.inFlight = some t → t.n < s.nextToken
  timerFresh : ∀ x ∈ s.entries, ∀ t, x.timer = some t → t.n < s.nextToken
  apart : ∀ x ∈ s.entries, ∀ y ∈ s.entries, ∀ t, x.timer = some t → y.inFlight ≠ some t
  expired : ∀ x ∈ s.entries, x.expired = true → x.inFlight.isSome = true

theorem entry_all_nodup : Entry.all.Nodup := by decide

theorem State.Ok.distinct {s : State} (hs : s.Ok) : s.entries.Pairwise fun a b => a.entry ≠ b.entry := by
  have h := entry_all_nodup
  rw [← hs.entries, List.nodup_iff_pairwise_ne, List.pairwise_map] at h
  exact h

theorem find_entry_unique {l : List EntryState} (hl : l.Pairwise fun a b => a.entry ≠ b.entry) {y : EntryState}
    (hy : y ∈ l) {e : Entry} (hye : y.entry = e) : l.find? (·.entry == e) = some y := by
  induction l with
  | nil => cases hy
  | cons x l ih =>
    rw [List.pairwise_cons] at hl
    rcases List.mem_cons.mp hy with rfl | hy
    · simp [hye]
    · have hx : (x.entry == e) = false := by
        simp only [beq_eq_false_iff_ne]; intro h; exact hl.1 y hy (h.trans hye.symm)
      rw [List.find?_cons, hx]; exact ih hl.2 hy

/-- Two entries of the same name are one. -/
theorem State.Ok.mem_unique {s : State} (hs : s.Ok) {x y : EntryState} (hx : x ∈ s.entries) (hy : y ∈ s.entries)
    (hxy : x.entry = y.entry) : x = y := by
  have h1 := find_entry_unique hs.distinct hx rfl
  have h2 := find_entry_unique hs.distinct hy hxy.symm
  rw [h1] at h2; exact Option.some.inj h2

/-- The entry `expiring?` names is in flight under the token, within its lease. -/
theorem expiring?_some {s : State} {t : Token} {e : Entry} (h : s.expiring? t = some e) :
    ∃ x ∈ s.entries, x.entry = e ∧ x.inFlight = some t ∧ x.expired = false := by
  unfold State.expiring? at h
  simp only [Option.map_eq_some_iff] at h
  obtain ⟨x, hx, rfl⟩ := h
  have hp := List.find?_some hx
  simp only [Bool.and_eq_true, beq_iff_eq, Bool.not_eq_true'] at hp
  exact ⟨x, List.mem_of_find?_eq_some hx, rfl, hp.1, hp.2⟩

theorem filter_entry_le_one {l : List EntryState} (hl : l.Pairwise fun a b => a.entry ≠ b.entry) (e : Entry) :
    (l.filter fun x => x.entry == e).length ≤ 1 := by
  induction l with
  | nil => simp
  | cons x l ih =>
    rw [List.pairwise_cons] at hl
    simp only [List.filter_cons]
    split
    · rename_i hx
      simp only [beq_iff_eq] at hx
      have : l.filter (fun x => x.entry == e) = [] := by
        rw [List.filter_eq_nil_iff]
        intro y hy hye
        simp only [beq_iff_eq] at hye
        exact hl.1 y hy (hx.trans hye.symm)
      simp [this]
    · exact ih hl.2

/-- Where `f` keeps no request in flight that was not, the count does not grow. -/
theorem filter_map_le (l : List EntryState) (f : EntryState → EntryState) (p : EntryState → Bool)
    (hf : ∀ x, p (f x) = true → p x = true) : ((l.map f).filter p).length ≤ (l.filter p).length := by
  induction l with
  | nil => simp
  | cons x l ih =>
    simp only [List.map_cons, List.filter_cons]
    by_cases h1 : p (f x) = true
    · simp only [h1, hf x h1, ite_true, List.length_cons]; omega
    · simp only [h1, Bool.false_eq_true, ite_false]
      split <;> (try simp only [List.length_cons]) <;> omega

theorem filter_update_le (l : List EntryState) (e : Entry) (f : EntryState → EntryState) (p : EntryState → Bool) :
    ((l.map fun x => if x.entry == e then f x else x).filter p).length ≤
      (l.filter p).length + (l.filter fun x => x.entry == e).length := by
  induction l with
  | nil => simp
  | cons x l ih =>
    simp only [List.map_cons, List.filter_cons]
    by_cases hx : (x.entry == e) = true
    · simp only [hx, ite_true]
      split <;> split <;> (try simp only [List.length_cons]) <;> omega
    · simp only [hx, Bool.false_eq_true, ite_false]
      split <;> (try simp only [List.length_cons]) <;> omega

theorem State.Ok.map {s s' : State} (hs : s.Ok) (f : EntryState → EntryState) (he : s'.entries = s.entries.map f)
    (hn : s'.nextToken = s.nextToken) (hentry : ∀ x, (f x).entry = x.entry)
    (hfl : ∀ x, (f x).inFlight = none ∨ (f x).inFlight = x.inFlight)
    (hti : ∀ x, (f x).timer = none ∨ (f x).timer = x.timer)
    (hact : ∀ x, ((f x).inFlight.isSome && !(f x).expired) = true → (x.inFlight.isSome && !x.expired) = true)
    (hexp : ∀ x ∈ s.entries, (f x).expired = true → (f x).inFlight.isSome = true) : s'.Ok where
  entries := by
    rw [he, List.map_map, ← hs.entries]
    congr 1; funext x; exact hentry x
  cap := by
    refine Nat.le_trans ?_ hs.cap
    simp only [State.active, he]
    exact filter_map_le _ _ _ hact
  tokens := by
    rw [he, List.pairwise_map]
    refine hs.tokens.imp fun {a b} hab t ha hb => ?_
    have ha' : a.inFlight = some t := by rcases hfl a with h' | h' <;> rw [h'] at ha <;> first | cases ha | exact ha
    have hb' : b.inFlight = some t := by rcases hfl b with h' | h' <;> rw [h'] at hb <;> first | cases hb | exact hb
    exact hab t ha' hb'
  timers := by
    rw [he, List.pairwise_map]
    refine hs.timers.imp fun {a b} hab t ha hb => ?_
    have ha' : a.timer = some t := by rcases hti a with h' | h' <;> rw [h'] at ha <;> first | cases ha | exact ha
    have hb' : b.timer = some t := by rcases hti b with h' | h' <;> rw [h'] at hb <;> first | cases hb | exact hb
    exact hab t ha' hb'
  fresh := by
    intro x hx t ht
    rw [he] at hx
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    rw [hn]
    rcases hfl y with h' | h' <;> rw [h'] at ht
    · cases ht
    · exact hs.fresh y hy t ht
  timerFresh := by
    intro x hx t ht
    rw [he] at hx
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    rw [hn]
    rcases hti y with h' | h' <;> rw [h'] at ht
    · cases ht
    · exact hs.timerFresh y hy t ht
  apart := by
    intro x hx y hy t hxt hyt
    rw [he] at hx hy
    obtain ⟨x0, hx0, rfl⟩ := List.mem_map.mp hx
    obtain ⟨y0, hy0, rfl⟩ := List.mem_map.mp hy
    have hx' : x0.timer = some t := by rcases hti x0 with h' | h' <;> rw [h'] at hxt <;> first | cases hxt | exact hxt
    have hy' : y0.inFlight = some t := by rcases hfl y0 with h' | h' <;> rw [h'] at hyt <;> first | cases hyt | exact hyt
    exact hs.apart x0 hx0 y0 hy0 t hx' hy'
  expired := by
    intro x hx h
    rw [he] at hx
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    exact hexp y hy h

/-- An update that keeps each entry's name, clears or keeps its request and its timer, counts no request toward `cap`
that did not, and marks `expired` only a request in flight. -/
theorem State.Ok.update {s : State} (hs : s.Ok) (e : Entry) (f : EntryState → EntryState) (hentry : ∀ x, (f x).entry = x.entry)
    (hfl : ∀ x, (f x).inFlight = none ∨ (f x).inFlight = x.inFlight)
    (hti : ∀ x, (f x).timer = none ∨ (f x).timer = x.timer)
    (hact : ∀ x, ((f x).inFlight.isSome && !(f x).expired) = true → (x.inFlight.isSome && !x.expired) = true)
    (hexp : ∀ x ∈ s.entries, x.entry = e → (f x).expired = true → (f x).inFlight.isSome = true) : (s.update e f).Ok :=
  hs.map _ rfl rfl (fun x => by (try dsimp only); split; exact hentry x; rfl)
    (fun x => by (try dsimp only); split; exact hfl x; exact .inr rfl)
    (fun x => by (try dsimp only); split; exact hti x; exact .inr rfl)
    (fun x => by (try dsimp only); split; exact hact x; exact id)
    (fun x hx => by
      (try dsimp only)
      split
      · rename_i h; exact hexp x hx (by simpa using h)
      · exact hs.expired x hx)

theorem State.Ok.startTimer {s : State} (hs : s.Ok) (e : Entry) (ms : Nat) : (s.startTimer e ms).state.Ok := by
  have hd := hs.distinct
  refine { entries := ?_, cap := ?_, tokens := ?_, timers := ?_, fresh := ?_, timerFresh := ?_, apart := ?_,
           expired := ?_ }
  · simp only [State.startTimer, State.update, List.map_map, ← hs.entries]
    congr 1; funext x; simp only [Function.comp]; split <;> rfl
  · refine Nat.le_trans ?_ hs.cap
    simp only [State.startTimer, State.update, State.active]
    exact filter_map_le _ _ _ (fun x h => by split at h <;> exact h)
  · simp only [State.startTimer, State.update, List.pairwise_map]
    refine hs.tokens.imp fun {a b} hab t ha hb => ?_
    split at ha <;> split at hb <;> exact hab t ha hb
  · simp only [State.startTimer, State.update, List.pairwise_map]
    refine List.Pairwise.imp_of_mem (fun {a b} ha hb hab => ?_) (hd.and hs.timers)
    intro t hta htb
    split at hta <;> split at htb
    · rename_i h1 h2; simp only [beq_iff_eq] at h1 h2; exact hab.1 (h1.trans h2.symm)
    · cases hta; have := hs.timerFresh b hb _ htb; simp at this
    · cases htb; have := hs.timerFresh a ha _ hta; simp at this
    · exact hab.2 t hta htb
  · intro x hx t ht
    simp only [State.startTimer, State.update] at hx ⊢
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    split at ht <;> have := hs.fresh y hy t ht <;> omega
  · intro x hx t ht
    simp only [State.startTimer, State.update] at hx ⊢
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    split at ht
    · cases ht; simp
    · have := hs.timerFresh y hy t ht; omega
  · intro x hx y hy t hxt hyt
    simp only [State.startTimer, State.update] at hx hy
    obtain ⟨x0, hx0, rfl⟩ := List.mem_map.mp hx
    obtain ⟨y0, hy0, rfl⟩ := List.mem_map.mp hy
    have hy' : y0.inFlight = some t := by split at hyt <;> exact hyt
    split at hxt
    · cases hxt; have := hs.fresh y0 hy0 _ hy'; simp at this
    · exact hs.apart x0 hx0 y0 hy0 t hxt hy'
  · intro x hx h
    simp only [State.startTimer, State.update] at hx
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    by_cases hc : (y.entry == e) = true
    · rw [ite_eq_left hc] at h ⊢; exact hs.expired y hy h
    · rw [ite_eq_right hc] at h ⊢; exact hs.expired y hy h

theorem State.Ok.startOne {s : State} (hs : s.Ok) (e : Entry) : (s.startOne e).state.Ok := by
  rcases startOne_cases s e with hc | ⟨x0, hx0, hx0e, _, hx0f, hlt, hc⟩ <;> rw [hc]
  · exact hs
  have hd := hs.distinct
  refine { entries := ?_, cap := ?_, tokens := ?_, timers := ?_, fresh := ?_, timerFresh := ?_, apart := ?_,
           expired := ?_ }
  · simp only [State.update, List.map_map, ← hs.entries]
    congr 1; funext x; simp only [Function.comp]; split <;> rfl
  · have h1 := filter_update_le s.entries e (fun x => { x with due := false, inFlight := some ⟨s.nextToken⟩ })
      (fun x => x.inFlight.isSome && !x.expired)
    have h2 := filter_entry_le_one hd e
    simp only [State.update, State.active] at h1 hlt ⊢
    unfold Refresh.cap at hlt ⊢
    omega
  · simp only [State.update, List.pairwise_map]
    refine List.Pairwise.imp_of_mem (fun {a b} ha hb hab => ?_) (hd.and hs.tokens)
    intro t hta htb
    split at hta <;> split at htb
    · rename_i h1 h2; simp only [beq_iff_eq] at h1 h2; exact hab.1 (h1.trans h2.symm)
    · cases hta; have := hs.fresh b hb _ htb; simp at this
    · cases htb; have := hs.fresh a ha _ hta; simp at this
    · exact hab.2 t hta htb
  · simp only [State.update, List.pairwise_map]
    refine hs.timers.imp fun {a b} hab t ha hb => ?_
    split at ha <;> split at hb <;> exact hab t ha hb
  · intro x hx t ht
    simp only [State.update] at hx ⊢
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    split at ht
    · cases ht; simp
    · have := hs.fresh y hy t ht; omega
  · intro x hx t ht
    simp only [State.update] at hx ⊢
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    split at ht <;> have := hs.timerFresh y hy t ht <;> omega
  · intro x hx y hy t hxt hyt
    simp only [State.update] at hx hy
    obtain ⟨x1, hx1, rfl⟩ := List.mem_map.mp hx
    obtain ⟨y1, hy1, rfl⟩ := List.mem_map.mp hy
    have hx' : x1.timer = some t := by split at hxt <;> exact hxt
    split at hyt
    · cases hyt; have := hs.timerFresh x1 hx1 _ hx'; simp at this
    · exact hs.apart x1 hx1 y1 hy1 t hx' hyt
  · intro x hx h
    simp only [State.update] at hx
    obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
    by_cases hc : (y.entry == e) = true
    · rw [ite_eq_left hc]; rfl
    · rw [ite_eq_right hc] at h ⊢; exact hs.expired y hy h

theorem State.Ok.start {s : State} (hs : s.Ok) : s.start.state.Ok :=
  start_state State.Ok (fun e _ h => h.startOne e) s hs

theorem State.Ok.andThen_start {st : Stepped} (hs : st.state.Ok) : (st.andThen State.start).state.Ok := State.Ok.start hs

/-- A due mark set, as a trigger sets it (the update `due`'s, `launched`'s and `sessionReset`'s steps make). -/
theorem State.Ok.markDue {s : State} (hs : s.Ok) (e : Entry) :
    (s.update e fun x => { x with due := true }).Ok :=
  hs.update _ _ (fun _ => rfl) (fun _ => .inr rfl) (fun _ => .inr rfl) (fun _ h => h) (fun x hx _ h => hs.expired x hx h)

/-- An answer or a failure ends its request: no longer in flight, its lease no longer counted. -/
theorem State.Ok.clear {s : State} (hs : s.Ok) (e : Entry) (n : Nat) :
    (s.update e fun x => { x with inFlight := none, failures := n, expired := false }).Ok :=
  hs.update e _ (fun _ => rfl) (fun _ => .inl rfl) (fun _ => .inr rfl) (fun _ h => by simp at h)
    (fun _ _ _ h => by simp at h)

/-- A timer taken: it is cleared and its entry made due. -/
theorem State.Ok.takeTimer {s : State} (hs : s.Ok) (e : Entry) :
    (s.update e fun x => { x with timer := none, due := true }).Ok :=
  hs.update _ _ (fun _ => rfl) (fun _ => .inr rfl) (fun _ => .inl rfl) (fun _ h => h) (fun x hx _ h => hs.expired x hx h)

/-- A lease fired with its request still in flight within it: the request runs on, outside the cap. -/
theorem State.Ok.expire {s : State} (hs : s.Ok) {t : Token} {e : Entry} (hx : s.expiring? t = some e) :
    (s.update e fun x => { x with expired := true }).Ok := by
  obtain ⟨y, hy, hye, hyt, _⟩ := expiring?_some hx
  refine hs.update e _ (fun _ => rfl) (fun _ => .inr rfl) (fun _ => .inr rfl) (fun _ h => by simp at h)
    (fun x hx' hxe _ => ?_)
  rw [hs.mem_unique hx' hy (hxe.trans hye.symm)]
  simp [hyt]

/-- Every step keeps the machine's invariant. -/
theorem State.Ok.step {s : State} (hs : s.Ok) (x : Input) : (s.step x).state.Ok := by
  cases x with
  | launched held =>
    exact State.Ok.start (hs.map (fun e => { e with due := true }) rfl rfl (fun _ => rfl) (fun _ => .inr rfl)
      (fun _ => .inr rfl) (fun _ h => h) (fun x hx h => hs.expired x hx h))
  | due entry => exact State.Ok.start (hs.markDue entry)
  | sessionReset =>
    refine State.Ok.start (hs.map (fun e => if e.entry.rule.pushSignalled then { e with due := true } else e) rfl rfl
      (fun x => by (try dsimp only); split <;> rfl) (fun x => by (try dsimp only); split <;> exact .inr rfl)
      (fun x => by (try dsimp only); split <;> exact .inr rfl) (fun x => by (try dsimp only); split <;> exact id)
      (fun x hx => by (try dsimp only); split <;> exact hs.expired x hx))
  | held on => exact State.Ok.start (hs.map id (by simp) rfl (fun _ => rfl) (fun _ => .inr rfl) (fun _ => .inr rfl)
      (fun _ h => h) (fun x hx h => hs.expired x hx h))
  | answered t next =>
    simp only [State.step]
    split
    · exact hs
    · rename_i entry _
      have hu := hs.clear entry 0
      split
      · exact State.Ok.andThen_start (hu.startTimer _ _)
      · exact State.Ok.andThen_start hu
  | failed t =>
    simp only [State.step]
    split
    · exact hs
    · rename_i entry _
      exact State.Ok.andThen_start ((hs.clear entry (s.failuresOf entry + 1)).startTimer _ _)
  | timerFired t =>
    simp only [State.step]
    split
    · exact State.Ok.start (hs.takeTimer _)
    · split
      · rename_i entry hx
        exact State.Ok.start (hs.expire hx)
      · exact hs

theorem ok_initial : Refresh.initial.Ok where
  entries := by simp [Refresh.initial, Entry.all]
  cap := by simp [Refresh.initial, State.active, Refresh.cap, Entry.all]
  tokens := by simp [Refresh.initial, Entry.all]
  timers := by simp [Refresh.initial, Entry.all]
  fresh := by simp [Refresh.initial]
  timerFresh := by simp [Refresh.initial]
  apart := by simp [Refresh.initial]
  expired := by simp [Refresh.initial]

theorem State.Ok.slotsOk {s : State} (hs : s.Ok) : s.slotsOk := by
  have hd := hs.distinct
  refine ⟨hs.cap, ?_, fun e => ?_, hs.entries⟩
  · rw [State.flying, List.nodup_iff_pairwise_ne]
    exact hs.tokens.filterMap _ (fun a b hab t ha t' hb heq => by subst heq; exact hab t ha hb)
  · refine Nat.le_trans ?_ (filter_entry_le_one hd e)
    rw [← List.filter_filter]
    have := List.filter_sublist (p := fun x : EntryState => x.inFlight.isSome)
      (l := s.entries.filter fun x => x.entry == e)
    rw [List.filter_filter] at this ⊢
    simp only [Bool.and_comm] at this ⊢
    exact this.length_le

/-- The states the machine reaches from a fresh one, whatever its inputs. -/
inductive Reaches : State → Prop
  | initial : Reaches initial
  | step {s : State} (x : Input) : Reaches s → Reaches (s.step x).state

theorem Reaches.ok {s : State} (h : Reaches s) : s.Ok := by
  induction h with
  | initial => exact ok_initial
  | step x _ ih => exact ih.step x

/-- At most `cap` (4) requests in flight within their lease, every request's token distinct, at most one request per
entry, in every state the machine reaches. -/
theorem rx_slots_always {s : State} (h : Reaches s) : s.slotsOk := h.ok.slotsOk

/-! ### No failure ends an entry's refresh -/

theorem update_running? {s : State} {t : Token} {e : Entry} (hr : s.running? t = some e) :
    ∃ x ∈ s.entries, x.entry = e ∧ x.inFlight = some t := by
  unfold State.running? at hr
  simp only [Option.map_eq_some_iff] at hr
  obtain ⟨x, hx, rfl⟩ := hr
  exact ⟨x, List.mem_of_find?_eq_some hx, rfl, by simpa using List.find?_some hx⟩

theorem find_timer_update (l : List EntryState) (e : Entry) (t : Token) (hfr : ∀ x ∈ l, x.timer ≠ some t)
    (hm : ∃ x ∈ l, x.entry = e) :
    ((l.map fun x => if x.entry == e then { x with timer := some t } else x).find? (·.timer == some t)).map
      (·.entry) = some e := by
  induction l with
  | nil => obtain ⟨_, h, _⟩ := hm; cases h
  | cons y l ih =>
    simp only [List.map_cons]
    by_cases hy : (y.entry == e) = true
    · simp only [hy, ite_true, List.find?_cons, beq_self_eq_true, Option.map_some]
      simpa using hy
    · simp only [hy, Bool.false_eq_true, ite_false, List.find?_cons]
      have : (y.timer == some t) = false := by simpa using hfr y (List.mem_cons_self ..)
      rw [this]
      refine ih (fun x hx => hfr x (List.mem_cons_of_mem _ hx)) ?_
      obtain ⟨x, hx, hxe⟩ := hm
      rcases List.mem_cons.mp hx with rfl | hx
      · simp [hxe] at hy
      · exact ⟨x, hx, hxe⟩

/-- A failure of a running request always starts that entry's retry timer, after `Account.retryDelay` of its failures,
and that timer makes the entry due when it fires: no failure ends an entry's refresh. -/
theorem rx_step_noGiveUp {s : State} (h : Reaches s) {t : Token} {e : Entry} (hr : s.running? t = some e) :
    ∃ t', Effect.startTimer t' (Account.retryDelay (s.failuresOf e + 1)) ∈ (s.step (.failed t)).effects ∧
      (s.step (.failed t)).state.timed? t' = some e := by
  have hs := h.ok
  refine ⟨⟨s.nextToken⟩, ?_, ?_⟩
  · simp only [State.step, hr, Stepped.andThen, startTimer_effects]
    simp [State.update]
  · simp only [State.step, hr, Stepped.andThen]
    rw [start_timed?]
    simp only [State.timed?, State.startTimer, State.update]
    refine find_timer_update (s.entries.map fun x => if x.entry == e then
        { x with inFlight := none, failures := s.failuresOf e + 1, expired := false } else x) e ⟨s.nextToken⟩ ?_ ?_
    · intro x hx hxt
      obtain ⟨y, hy, rfl⟩ := List.mem_map.mp hx
      have : y.timer = some ⟨s.nextToken⟩ := by split at hxt <;> exact hxt
      have := hs.timerFresh y hy _ this; simp at this
    · obtain ⟨x, hx, hxe, _⟩ := update_running? hr
      exact ⟨_, List.mem_map_of_mem hx, by simp [hxe]⟩

/-! ### Idle: no due entry waits for a free slot -/

/-- Unheld and launched, no entry is due without a request in flight while a slot is free (fewer than `cap` requests
in flight within their lease). -/
def State.Idle (s : State) : Prop :=
  s.held = false → s.launched = true → ∀ x ∈ s.entries, x.due = true → x.inFlight.isSome = true ∨ cap ≤ s.active

theorem Entry.mem_all (e : Entry) : e ∈ Entry.all := by cases e <;> decide

theorem filter_map_ge (l : List EntryState) (f : EntryState → EntryState) (p : EntryState → Bool)
    (hf : ∀ x, p x = true → p (f x) = true) : (l.filter p).length ≤ ((l.map f).filter p).length := by
  induction l with
  | nil => simp
  | cons x l ih =>
    simp only [List.map_cons, List.filter_cons]
    by_cases h1 : p x = true
    · simp only [h1, hf x h1, ite_true, List.length_cons]; omega
    · simp only [h1, Bool.false_eq_true, ite_false]
      split <;> (try simp only [List.length_cons]) <;> omega

theorem startOne_count_mono (s : State) (e : Entry) : s.active ≤ (s.startOne e).state.active := by
  rcases startOne_cases s e with hc | ⟨_, _, _, _, _, _, hc⟩ <;> rw [hc]
  · exact Nat.le_refl _
  · simp only [State.active, State.update]
    exact filter_map_ge _ _ _ (fun x h => by split <;> simp_all)

theorem startOne_other (s : State) (e : Entry) :
    ∀ y ∈ (s.startOne e).state.entries, y.entry ≠ e → y ∈ s.entries := by
  intro y hy hne
  rcases startOne_cases s e with hc | ⟨_, _, _, _, _, _, hc⟩ <;> rw [hc] at hy
  · exact hy
  · simp only [State.update] at hy
    obtain ⟨x, hx, rfl⟩ := List.mem_map.mp hy
    split
    · rename_i h; simp only [beq_iff_eq] at h; simp [h] at hne
    · exact hx

theorem startOne_idle {s : State} (hs : s.Ok) (e : Entry) :
    ∀ y ∈ (s.startOne e).state.entries, y.entry = e → y.due = true →
      y.inFlight.isSome = true ∨ cap ≤ (s.startOne e).state.active := by
  intro y hy hye hyd
  unfold State.startOne at hy ⊢
  cases hf : s.entries.find? (·.entry == e) with
  | none =>
    simp only [hf] at hy
    have := find_entry_unique hs.distinct hy hye
    rw [hf] at this; cases this
  | some x =>
    simp only [hf] at hy ⊢
    by_cases hc : (x.due && x.inFlight.isNone && decide (s.active < cap)) = true
    · simp only [hc, ite_true, State.update] at hy
      obtain ⟨z, _, rfl⟩ := List.mem_map.mp hy
      split at hyd
      · cases hyd
      · rename_i h
        have : (if (z.entry == e) = true then
            ({ z with due := false, inFlight := some ⟨s.nextToken⟩ } : EntryState) else z) = z := by simp [h]
        rw [this] at hye; simp only [beq_iff_eq] at h; exact absurd hye h
    · simp only [hc, Bool.false_eq_true, ite_false, Stepped.none] at hy ⊢
      have hxy := find_entry_unique hs.distinct hy hye
      rw [hf] at hxy; cases hxy
      simp only [Bool.and_eq_true, Option.isNone_iff_eq_none, decide_eq_true_eq, not_and] at hc
      by_cases hfl : y.inFlight = none
      · exact .inr (Nat.le_of_not_lt (hc ⟨hyd, hfl⟩))
      · exact .inl (Option.isSome_iff_ne_none.mpr hfl)

theorem startFold_idle : ∀ (l done : List Entry) (acc : Stepped), acc.state.Ok →
    (∀ x ∈ acc.state.entries, x.entry ∈ done → x.due = true → x.inFlight.isSome = true ∨ cap ≤ acc.state.active) →
    ∀ x ∈ (startFold l acc).state.entries, x.entry ∈ done ++ l → x.due = true →
      x.inFlight.isSome = true ∨ cap ≤ (startFold l acc).state.active
  | [], done, acc, _, h => by simpa [startFold] using h
  | e :: l, done, acc, hok, h => by
    rw [startFold_cons]
    have key := startFold_idle l (done ++ [e]) (acc.andThen fun (s : State) => s.startOne e) (hok.startOne e) ?_
    · intro x hx hxd hdue
      exact key x hx (by simpa using hxd) hdue
    · intro x hx hxd hdue
      show x.inFlight.isSome = true ∨ cap ≤ (acc.state.startOne e).state.active
      by_cases hxe : x.entry = e
      · exact startOne_idle hok e x hx hxe hdue
      · have hx0 := startOne_other acc.state e x hx hxe
        have hd : x.entry ∈ done := by
          rcases List.mem_append.mp hxd with h' | h'
          · exact h'
          · simp at h'; exact absurd h' hxe
        rcases h x hx0 hd hdue with h' | h'
        · exact .inl h'
        · exact .inr (Nat.le_trans h' (startOne_count_mono _ _))

theorem start_idle {s : State} (hs : s.Ok) : s.start.state.Idle := by
  intro hh hl x hx hdue
  by_cases hc : (s.held || !s.launched) = true
  · have he : s.start = Stepped.none s := by rw [start_eq]; simp [hc]
    rw [he] at hh hl; simp only [Stepped.none] at hh hl; simp [hh, hl] at hc
  · have he : s.start = startFold Entry.all (Stepped.none s) := by rw [start_eq]; simp only [hc]; rfl
    rw [he] at hx ⊢
    exact startFold_idle Entry.all [] (Stepped.none s) hs (fun _ _ h => by cases h) x hx
      (by simpa using Entry.mem_all x.entry) hdue

theorem idle_step {s : State} (hs : s.Ok) (hi : s.Idle) (x : Input) : (s.step x).state.Idle := by
  cases x with
  | launched held => exact start_idle (hs.map (fun e => { e with due := true }) rfl rfl (fun _ => rfl) (fun _ => .inr rfl)
      (fun _ => .inr rfl) (fun _ h => h) (fun x hx h => hs.expired x hx h))
  | due entry => exact start_idle (hs.markDue entry)
  | sessionReset =>
    exact start_idle (hs.map (fun e => if e.entry.rule.pushSignalled then { e with due := true } else e) rfl rfl
      (fun x => by (try dsimp only); split <;> rfl) (fun x => by (try dsimp only); split <;> exact .inr rfl)
      (fun x => by (try dsimp only); split <;> exact .inr rfl) (fun x => by (try dsimp only); split <;> exact id)
      (fun x hx => by (try dsimp only); split <;> exact hs.expired x hx))
  | held on => exact start_idle (hs.map id (by simp) rfl (fun _ => rfl) (fun _ => .inr rfl) (fun _ => .inr rfl)
      (fun _ h => h) (fun x hx h => hs.expired x hx h))
  | answered t next =>
    simp only [State.step]
    split
    · exact hi
    · rename_i entry _
      have hu := hs.clear entry 0
      split
      · exact start_idle (hu.startTimer _ _)
      · exact start_idle hu
  | failed t =>
    simp only [State.step]
    split
    · exact hi
    · rename_i entry _
      exact start_idle ((hs.clear entry (s.failuresOf entry + 1)).startTimer _ _)
  | timerFired t =>
    simp only [State.step]
    split
    · exact start_idle (hs.takeTimer _)
    · split
      · rename_i entry hx
        exact start_idle (hs.expire hx)
      · exact hi

/-! ### Examples, checked -/

-- A launch during a catch-up sends nothing (`rx_held_sends_nothing`); a hold midway stops new sends.
#guard (initial.step (.launched true)).effects.all fun e => !e.isSend
#guard ((initial.step (.launched false)).state.step (.held true)).effects.all fun e => !e.isSend
-- Launched unheld: four in flight (`cap`), distinct tokens, one per entry (`rx_slots_always`).
#guard (initial.step (.launched false)).state.inFlight == cap
#guard (initial.step (.launched false)).state.flying == [⟨0⟩, ⟨1⟩, ⟨2⟩, ⟨3⟩]
-- A failure starts its entry's retry timer, which makes it due when it fires (`rx_step_noGiveUp`).
#guard (((initial.step (.launched false)).state.step (.failed ⟨0⟩)).effects.contains (.startTimer ⟨4⟩ 200))
#guard ((initial.step (.launched false)).state.step (.failed ⟨0⟩)).state.timed? ⟨4⟩ == some .appConfiguration

theorem idle_initial : Refresh.initial.Idle := by
  intro _ hl; simp [Refresh.initial] at hl

/-- Unheld and launched, no reachable state leaves a due entry idle while a slot is free. -/
theorem idle_always {s : State} (h : Reaches s) : s.Idle := by
  induction h with
  | initial => exact idle_initial
  | step x hr ih => exact idle_step hr.ok ih x

end SyncCore.Refresh
