import Proofs.Channels.Plans

/-! The channel machine's liveness facts (M3 Task 4): one entry per channel; every token an entry awaits was drawn
from the counter, and no two entries await one token (nor an entry's view timer its running token); an idle channel
wants nothing and holds nothing; and every channel stays reachable while the pushes say so (the world's always do).
Every step keeps them (`live_step`). The world's channel invariant reads them: an input reaches the one channel that
awaits its token, and a terminal world's idle channels are settled. -/

namespace SyncCore.Channels

variable {H : Type}

/-- An idle channel wants nothing and holds nothing; the channel is reachable. -/
structure Calm (c : Channel H) : Prop where
  settled : c.running = none → c.wantPoll = false ∧ c.wantReset = false ∧ c.held = #[]
  reach : c.reachable = true

structure Live (s : State H) : Prop where
  nodup : (s.channels.map (·.1)).Nodup
  lt : ∀ e ∈ s.channels, ∀ t, e.2.awaits t = true → t.n < s.nextToken
  uniq : ∀ e₁ ∈ s.channels, ∀ e₂ ∈ s.channels, ∀ t, e₁.2.awaits t = true → e₂.2.awaits t = true → e₁.1 = e₂.1
  own : ∀ e ∈ s.channels, ∀ r, e.2.running = some r → e.2.viewTimer ≠ some r.token
  calm : ∀ e ∈ s.channels, Calm e.2

/-- Every token `c` awaits, the channel's entry already awaits. -/
def Inh (s : State H) (id : ChannelId) (c : Channel H) : Prop := ∀ t, c.awaits t = true → (s.get id).awaits t = true

/-! ### The entries -/

theorem awaits_default (t : Token) : (({} : Channel H)).awaits t = false := by
  simp [Channel.awaits]

theorem calm_default : Calm ({} : Channel H) := ⟨fun _ => ⟨rfl, rfl, rfl⟩, rfl⟩

theorem lookup_of_mem {l : List (ChannelId × Channel H)} (hn : (l.map (·.1)).Nodup) {id : ChannelId} {c : Channel H}
    (h : (id, c) ∈ l) : l.lookup id = some c := by
  induction l with
  | nil => cases h
  | cons x rest ih =>
    obtain ⟨k, v⟩ := x
    simp only [List.map_cons, List.nodup_cons, List.mem_map] at hn
    rcases List.mem_cons.mp h with h1 | h1
    · simp only [Prod.mk.injEq] at h1; obtain ⟨rfl, rfl⟩ := h1; simp [List.lookup]
    · have hk : id ≠ k := by
        intro e; subst e; exact hn.1 ⟨(id, c), h1, rfl⟩
      have : (id == k) = false := by simpa using hk
      simp only [List.lookup, this]
      exact ih hn.2 h1

theorem get_of_mem {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (h : (id, c) ∈ s.channels) :
    s.get id = c := by
  simp [State.get, lookup_of_mem hs.nodup h]

theorem get_awaits {s : State H} {id : ChannelId} {t : Token} (h : (s.get id).awaits t = true) :
    ∃ c, (id, c) ∈ s.channels ∧ c.awaits t = true := by
  unfold State.get at h
  cases hl : s.channels.lookup id with
  | none => rw [hl] at h; simp [awaits_default] at h
  | some c => rw [hl] at h; exact ⟨c, mem_of_lookup hl, h⟩

theorem calm_get {s : State H} (hs : Live s) (id : ChannelId) : Calm (s.get id) := by
  unfold State.get
  cases hl : s.channels.lookup id with
  | none => exact calm_default
  | some c => exact hs.calm _ (mem_of_lookup hl)

theorem own_get {s : State H} (hs : Live s) (id : ChannelId) :
    ∀ r, (s.get id).running = some r → (s.get id).viewTimer ≠ some r.token := by
  unfold State.get
  cases hl : s.channels.lookup id with
  | none => intro r h; simp at h
  | some c => exact hs.own _ (mem_of_lookup hl)

theorem inh_get (s : State H) (id : ChannelId) : Inh s id (s.get id) := fun _ h => h

theorem awaiting_mem {s : State H} {t : Token} {id : ChannelId} {c : Channel H} (h : s.awaiting t = some (id, c)) :
    (id, c) ∈ s.channels ∧ c.awaits t = true := by
  unfold State.awaiting at h
  exact ⟨List.mem_of_find?_eq_some h, by simpa using List.find?_some h⟩

theorem live_set {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} {n : Nat} (hn : s.nextToken ≤ n)
    (hnew : ∀ t, c.awaits t = true → (s.get id).awaits t = true ∨ (s.nextToken ≤ t.n ∧ t.n < n))
    (hown : ∀ r, c.running = some r → c.viewTimer ≠ some r.token) (hc : Calm c) :
    Live (({ s with nextToken := n } : State H).set id c) := by
  have old : ∀ e ∈ (({ s with nextToken := n } : State H).set id c).channels, e = (id, c) ∨ (e ∈ s.channels ∧ e.1 ≠ id) := by
    intro e he
    simp only [State.set, List.mem_cons, List.mem_filter, bne_iff_ne, ne_eq] at he
    rcases he with rfl | ⟨he, hne⟩
    · exact .inl rfl
    · exact .inr ⟨he, hne⟩
  -- a token the new entry awaits is the old entry's, so no other channel's, or fresh
  have newTok : ∀ t, c.awaits t = true → ∀ e ∈ s.channels, e.1 ≠ id → e.2.awaits t = false := by
    intro t ht e he hne
    cases hea : e.2.awaits t
    · rfl
    · rcases hnew t ht with h | ⟨h1, _⟩
      · obtain ⟨c0, hc0, hc0t⟩ := get_awaits h
        exact absurd (hs.uniq _ hc0 _ he t hc0t hea).symm hne
      · have := hs.lt e he t hea; omega
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · show (((id, c) :: (s.channels.filter (·.1 != id))).map (·.1)).Nodup
    rw [List.map_cons, List.nodup_cons]
    refine ⟨fun hm => ?_, hs.nodup.sublist (List.Sublist.map _ List.filter_sublist)⟩
    obtain ⟨e, he, heq⟩ := List.mem_map.mp hm
    have := (List.mem_filter.mp he).2
    simp [heq] at this
  · intro e he t ht
    show t.n < n
    rcases old e he with rfl | ⟨he, _⟩
    · rcases hnew t ht with h | ⟨_, h⟩
      · obtain ⟨c0, hc0, hc0t⟩ := get_awaits h
        have := hs.lt _ hc0 t hc0t; omega
      · exact h
    · have := hs.lt e he t ht; omega
  · intro e₁ he₁ e₂ he₂ t h₁ h₂
    rcases old e₁ he₁ with rfl | ⟨he₁, hne₁⟩ <;> rcases old e₂ he₂ with rfl | ⟨he₂, hne₂⟩
    · rfl
    · rw [newTok t h₁ e₂ he₂ hne₂] at h₂; cases h₂
    · rw [newTok t h₂ e₁ he₁ hne₁] at h₁; cases h₁
    · exact hs.uniq e₁ he₁ e₂ he₂ t h₁ h₂
  · intro e he r hr
    rcases old e he with rfl | ⟨he, _⟩
    · exact hown r hr
    · exact hs.own e he r hr
  · intro e he
    rcases old e he with rfl | ⟨he, _⟩
    · exact hc
    · exact hs.calm e he

/-- `set` without drawing a token. -/
theorem live_set' {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (hi : Inh s id c)
    (hown : ∀ r, c.running = some r → c.viewTimer ≠ some r.token) (hc : Calm c) : Live (s.set id c) :=
  live_set (n := s.nextToken) hs (Nat.le_refl _) (fun t ht => .inl (hi t ht)) hown hc

/-! ### The building blocks keep it -/

/-- The steps' results: `Live`, with the counter never going back. -/
def LiveR (s : State H) (r : Stepped H) : Prop := Live r.state ∧ s.nextToken ≤ r.state.nextToken

theorem liveR_none {s : State H} (hs : Live s) : LiveR s (Stepped.none s) := ⟨hs, Nat.le_refl _⟩

theorem liveR_set {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (hi : Inh s id c)
    (hown : ∀ r, c.running = some r → c.viewTimer ≠ some r.token) (hc : Calm c) :
    LiveR s (Stepped.none (s.set id c)) := ⟨live_set' hs hi hown hc, Nat.le_refl _⟩

theorem liveR_andThen {s : State H} {r : Stepped H} {next : State H → Stepped H} (h1 : LiveR s r)
    (h2 : LiveR r.state (next r.state)) : LiveR s (r.andThen next) :=
  ⟨h2.1, Nat.le_trans h1.2 h2.2⟩

/-- A run: the entry's view timer is the entry's own, and the running token is fresh. -/
theorem liveR_run {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} {running : Token → Running}
    {effect : Token → Effect H} (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true)
    (htok : (running s.token).token = s.token) (hr : c.reachable = true) :
    LiveR s (s.run id c running effect) := by
  refine ⟨live_set (n := s.nextToken + 1) hs (Nat.le_succ _) ?_ ?_ ⟨fun h => by simp at h, hr⟩, Nat.le_succ _⟩
  · intro t ht
    simp only [Channel.awaits, Option.map_some, Bool.or_eq_true, beq_iff_eq, Option.getD_some] at ht
    rcases ht with ht | ht
    · right; rw [← ht, htok]; simp [State.token]
    · left; exact hv t (by simpa using ht)
  · intro r hrun hvt
    simp only [Option.some.injEq] at hrun; subst hrun
    rw [htok] at hvt
    obtain ⟨c0, hc0, hc0t⟩ := get_awaits (hv _ hvt)
    have := hs.lt _ hc0 _ hc0t
    simp [State.token] at this

theorem liveR_send {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true) (hr : c.reachable = true) (req : Request)
    (basis : Option ChannelState) (f : Nat) : LiveR s (s.send id c req basis f) :=
  liveR_run hs hv rfl hr

theorem liveR_poll {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true) (hr : c.reachable = true) :
    LiveR s (s.poll id c) :=
  liveR_run hs hv rfl hr

theorem liveR_reset {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true) (hr : c.reachable = true) :
    LiveR s (s.reset id c) :=
  liveR_run hs hv rfl hr

theorem liveR_commit {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true) (hr : c.reachable = true) (p : WritePlan H)
    (a : After) : LiveR s (s.commit id c p a) :=
  liveR_run hs hv rfl hr

theorem liveR_retry {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true) (hr : c.reachable = true) (req : Request)
    (basis : Option ChannelState) (f : Nat) : LiveR s (s.retry id c req basis f) :=
  liveR_run hs hv rfl hr

theorem settle_channels (s : State H) (id : ChannelId) : (s.settle id).state.channels = s.channels ∧
    (s.settle id).state.nextToken = s.nextToken := by
  unfold State.settle; split <;> exact ⟨rfl, rfl⟩

theorem live_congr {s s' : State H} (hs : Live s) (hc : s'.channels = s.channels) (hn : s'.nextToken = s.nextToken) :
    Live s' :=
  ⟨hc ▸ hs.nodup, fun e he t ht => hn ▸ hs.lt e (hc ▸ he) t ht,
    fun e₁ h₁ e₂ h₂ t a b => hs.uniq e₁ (hc ▸ h₁) e₂ (hc ▸ h₂) t a b, fun e he => hs.own e (hc ▸ he),
    fun e he => hs.calm e (hc ▸ he)⟩

theorem liveR_settle {s : State H} (hs : Live s) (id : ChannelId) : LiveR s (s.settle id) :=
  ⟨live_congr hs (settle_channels s id).1 (settle_channels s id).2, Nat.le_of_eq (settle_channels s id).2.symm⟩

/-- An idle channel that wants no reset and holds nothing waits for its view timer, or polls. -/
theorem liveR_viewTimer {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (hi : Inh s id c)
    (hown : ∀ r, c.running = some r → c.viewTimer ≠ some r.token) (hc : Calm c) (m : Nat) :
    LiveR s (s.viewTimer id c m) := by
  unfold State.viewTimer
  split
  · rename_i hcond
    have hnone : c.viewTimer = none := by
      simp only [Bool.and_eq_true, Option.isNone_iff_eq_none] at hcond; exact hcond.1.1.2
    refine ⟨live_set (n := s.nextToken + 1) hs (Nat.le_succ _) ?_ ?_ ⟨fun h => hc.settled h, hc.reach⟩, Nat.le_succ _⟩
    · intro t ht
      simp only [Channel.awaits, Bool.or_eq_true, beq_iff_eq] at ht
      rcases ht with ht | ht
      · left; exact hi t (by simp [Channel.awaits, ht])
      · right; simp only [Option.some.injEq] at ht; subst ht; simp [State.token]
    · intro r hrun hvt
      have hrun' : c.running = some r := hrun
      have hlt : r.token.n < s.nextToken := by
        obtain ⟨c0, hc0, hc0t⟩ := get_awaits (hi r.token (by simp [Channel.awaits, hrun']))
        exact hs.lt _ hc0 _ hc0t
      have hvt' : s.token = r.token := by simpa using hvt
      rw [← hvt'] at hlt; simp [State.token] at hlt
  · exact liveR_set hs hi hown hc

theorem liveR_pollOrWait {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (hi : Inh s id c)
    (hidle : c.running = none) (hres : c.wantReset = false) (hheld : c.held = #[]) (hr : c.reachable = true) :
    LiveR s (s.pollOrWait id c) := by
  unfold State.pollOrWait
  split
  · exact liveR_poll hs (fun t ht => hi t (by simp [Channel.awaits, ht])) hr
  · exact liveR_viewTimer (c := { c with wantPoll := false, viewWant := false }) hs (fun t ht => hi t (by simpa [Channel.awaits] using ht))
      (fun r h => by simp [hidle] at h) ⟨fun _ => ⟨rfl, hres, hheld⟩, hr⟩ _

theorem liveR_sequenceHeld {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (hi : Inh s id c)
    (hidle : c.running = none) (hres : c.wantReset = false) (hr : c.reachable = true) :
    LiveR s (s.sequenceHeld id c) := by
  have hi' : ∀ (c' : Channel H), c'.running = c.running → c'.viewTimer = c.viewTimer → Inh s id c' := by
    intro c' h1 h2 t ht
    exact hi t (by simpa [Channel.awaits, h1, h2] using ht)
  unfold State.sequenceHeld
  split
  · exact liveR_pollOrWait (c := { c with held := #[], sources := #[], wantPoll := true }) hs (hi' _ rfl rfl) hidle hres
      rfl hr
  · dsimp only
    split
    · exact liveR_pollOrWait hs (hi' _ rfl rfl) hidle hres rfl hr
    · exact liveR_commit (c := { c with held := #[], sources := #[] }) hs
        (fun t ht => hi t (by have ht' : c.viewTimer = some t := ht; simp [Channel.awaits, ht'])) hr _ _

theorem liveR_next {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (hi : Inh s id c)
    (hown : ∀ r, c.running = some r → c.viewTimer ≠ some r.token) (hr : c.reachable = true) :
    LiveR s (s.next id c) := by
  have hi' : ∀ (c' : Channel H), c'.running = c.running → c'.viewTimer = c.viewTimer → Inh s id c' := by
    intro c' h1 h2 t ht
    exact hi t (by simpa [Channel.awaits, h1, h2] using ht)
  unfold State.next
  split
  · rename_i hbusy
    exact liveR_set hs hi hown ⟨fun h => by simp [Channel.idle, h] at hbusy, hr⟩
  split
  · rename_i hidle _
    have hidle' : c.running = none := by simpa [Channel.idle] using hidle
    have h1 := live_set' hs (hi' { c with held := #[], sources := #[], wantPoll := false, wantReset := false } rfl rfl)
      (fun r h => by simp [hidle'] at h) ⟨fun _ => ⟨rfl, rfl, rfl⟩, hr⟩
    exact ⟨(liveR_settle h1 id).1, (liveR_settle h1 id).2⟩
  split
  · exact liveR_reset hs (fun t ht => hi t (by simp [Channel.awaits, ht])) hr
  split
  · rename_i hidle _ _ _
    exact liveR_sequenceHeld hs hi (by simpa [Channel.idle] using hidle) (by simpa using ‹¬c.wantReset = true›) hr
  · rename_i hidle _ _ hh
    exact liveR_pollOrWait hs hi (by simpa [Channel.idle] using hidle) (by simpa using ‹¬c.wantReset = true›)
      (by simpa using hh) hr

/-! ### `next` overwrites the channel's entry -/

theorem filter_set (l : List (ChannelId × Channel H)) (id : ChannelId) (a : Channel H) :
    ((id, a) :: l.filter (·.1 != id)).filter (·.1 != id) = l.filter (·.1 != id) := by
  simp [List.filter_cons, List.filter_filter]

theorem set_set (s : State H) (id : ChannelId) (a b : Channel H) : (s.set id a).set id b = s.set id b := by
  simp only [State.set]; rw [filter_set]

theorem set_with_set (s : State H) (id : ChannelId) (a b : Channel H) (n : Nat) :
    ({ s.set id a with nextToken := n } : State H).set id b = ({ s with nextToken := n } : State H).set id b := by
  simp only [State.set]; rw [filter_set]

theorem run_set (s : State H) (id : ChannelId) (a c : Channel H) (r : Token → Running) (e : Token → Effect H) :
    (s.set id a).run id c r e = s.run id c r e := by
  simp [State.run, State.set, State.token, List.filter_cons, List.filter_filter]

theorem settle_set (s : State H) (id : ChannelId) (a : Channel H) :
    (s.set id a).settle id = { (s.settle id) with state := (s.settle id).state.set id a } := by
  unfold State.settle
  by_cases h : id ∈ s.accountAsked <;> simp [h, State.set, Stepped.none]

theorem viewTimer_set (s : State H) (id : ChannelId) (a c : Channel H) (m : Nat) :
    (s.set id a).viewTimer id c m = s.viewTimer id c m := by
  unfold State.viewTimer
  split
  · rename_i h
    rw [if_pos (by simpa [State.set] using h)]
    simp [State.set, State.token, List.filter_cons, List.filter_filter]
  · rename_i h
    rw [if_neg (by simpa [State.set] using h), set_set]

theorem pollOrWait_set (s : State H) (id : ChannelId) (a c : Channel H) :
    (s.set id a).pollOrWait id c = s.pollOrWait id c := by
  unfold State.pollOrWait State.poll; split
  · exact run_set ..
  · exact viewTimer_set ..

theorem sequenceHeld_set (s : State H) (id : ChannelId) (a c : Channel H) :
    (s.set id a).sequenceHeld id c = s.sequenceHeld id c := by
  unfold State.sequenceHeld; split
  · exact pollOrWait_set ..
  · dsimp only; split
    · exact pollOrWait_set ..
    · unfold State.commit; exact run_set ..

theorem next_set (s : State H) (id : ChannelId) (a c : Channel H) : (s.set id a).next id c = s.next id c := by
  unfold State.next
  split
  · rw [set_set]
  split
  · rw [set_set]
  split
  · unfold State.reset; exact run_set ..
  split
  · exact sequenceHeld_set ..
  · exact pollOrWait_set ..

/-! ### The inputs keep it -/

theorem liveR_onStateRead {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true) (hr : c.reachable = true) (reset : Bool)
    (stored : Option ChannelState) : LiveR s (s.onStateRead id c reset stored) := by
  unfold State.onStateRead; dsimp only
  split
  · exact liveR_send (c := { c with running := none, stored }) hs hv hr _ _ _
  · exact liveR_send (c := { c with running := none, stored }) hs hv hr _ _ _

theorem liveR_exclude {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (hr : c.reachable = true) :
    LiveR s (s.exclude id c) :=
  liveR_next hs (fun t ht => by simp [Channel.awaits] at ht) (fun r h => by simp at h) hr

theorem liveR_idle {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true) (hidle : c.running = none) : Inh s id c := by
  intro t ht
  simp only [Channel.awaits, hidle, Option.map_none, Option.getD_none, Bool.false_or, beq_iff_eq] at ht
  exact hv t ht

theorem liveR_onAnswer {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true) (hr : c.reachable = true) (req : Request)
    (basis : Option ChannelState) (f : Nat) (a : Answer H) : LiveR s (s.onAnswer id c req basis f a) := by
  unfold State.onAnswer
  dsimp only
  split
  · split
    · refine liveR_commit hs ?_ ?_ _ _ <;> first | exact hr | exact fun t ht => hv t ht
    · exact liveR_next hs (liveR_idle hs (fun t ht => hv t ht) rfl) (fun r h => by simp at h) hr
  · refine liveR_commit hs ?_ ?_ _ _ <;> first | exact hr | exact fun t ht => hv t ht
  · refine liveR_commit hs ?_ ?_ _ _ <;> first | exact hr | exact fun t ht => hv t ht
  · exact liveR_exclude hs hr
  · exact liveR_exclude hs hr
  · split
    · exact liveR_next hs (liveR_idle hs (fun t ht => hv t ht) rfl) (fun r h => by simp at h) hr
    · exact liveR_retry hs hv hr _ _ _

theorem liveR_onCommitted {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hv : ∀ t, c.viewTimer = some t → (s.get id).awaits t = true) (hr : c.reachable = true) (planned : ChannelState)
    (after : After) (result : CommitResult) : LiveR s (s.onCommitted id c planned after result) := by
  have nextOk : ∀ (c' : Channel H), c'.running = none → c'.viewTimer = c.viewTimer → c'.reachable = true →
      LiveR s (s.next id c') := fun c' h1 h2 h3 =>
    liveR_next hs (liveR_idle hs (fun t ht => hv t (h2 ▸ ht)) h1) (fun r h => by simp [h1] at h) h3
  unfold State.onCommitted
  dsimp only
  split
  · exact nextOk _ rfl rfl hr
  · exact nextOk _ rfl rfl hr
  · exact nextOk _ rfl rfl hr
  · rw [settle_set]
    have hst := liveR_settle hs id
    have hc := settle_channels s id
    have hn := liveR_next (c := { c with running := none, stored := some planned }) hst.1
      (liveR_idle hst.1 (fun t ht => by
        have := hv t ht
        unfold State.get at this ⊢; rw [hc.1]; exact this) rfl) (fun r h => by simp at h) hr
    refine ⟨?_, ?_⟩
    · show Live ((((s.settle id).state.set id _).next id _).state)
      rw [next_set]; exact hn.1
    · show s.nextToken ≤ ((((s.settle id).state.set id _).next id _).state).nextToken
      rw [next_set]; exact Nat.le_trans hst.2 hn.2
  · exact nextOk _ rfl rfl hr
  · exact nextOk _ rfl rfl hr

/-- An entry the state holds: its own view timer is awaited by it, and it is reachable. -/
theorem entry_facts {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (h : (id, c) ∈ s.channels) :
    (∀ t, c.viewTimer = some t → (s.get id).awaits t = true) ∧ c.reachable = true ∧ Inh s id c ∧
      (∀ r, c.running = some r → c.viewTimer ≠ some r.token) := by
  have hg := get_of_mem hs h
  refine ⟨fun t ht => by rw [hg]; simp [Channel.awaits, ht], (hs.calm _ h).reach, fun t ht => by rw [hg]; exact ht,
    hs.own _ h⟩

theorem get_facts {s : State H} (hs : Live s) (id : ChannelId) :
    (∀ t, (s.get id).viewTimer = some t → (s.get id).awaits t = true) ∧ (s.get id).reachable = true := by
  refine ⟨fun t ht => by simp [Channel.awaits, ht], (calm_get hs id).reach⟩

theorem liveR_onTimerFired {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} (h : (id, c) ∈ s.channels)
    (t : Token) : LiveR s (s.onTimerFired id c t) := by
  obtain ⟨hv, hr, hi, hown⟩ := entry_facts hs h
  unfold State.onTimerFired
  split
  · split
    · split
      · exact liveR_next hs (liveR_idle hs (fun t ht => hv t ht) rfl) (fun r h => by simp at h) hr
      · exact liveR_send hs hv hr _ _ _
    · exact liveR_none hs
  · split
    · dsimp only
      split
      · rename_i hidle
        exact liveR_next hs (fun t' ht' => hi t' (by
            simp only [Channel.awaits, Bool.or_eq_true, beq_iff_eq] at ht' ⊢
            rcases ht' with ht' | ht'
            · exact .inl ht'
            · simp at ht')) (fun r hr' => by simp at hr' ⊢) hr
      · rename_i hbusy
        refine liveR_set hs (fun t' ht' => hi t' (by
            simp only [Channel.awaits, Bool.or_eq_true, beq_iff_eq] at ht' ⊢
            rcases ht' with ht' | ht'
            · exact .inl ht'
            · simp at ht')) (fun r hr' => by simp) ⟨fun hn => ?_, hr⟩
        simp only [Channel.idle, Option.isNone_iff_eq_none] at hbusy
        exact absurd hn hbusy
    · exact liveR_none hs

/-- The reachability a push reports. -/
def _root_.SyncCore.Channels.ChannelGroup.reach : ChannelGroup H → Bool
  | .updates _ _ reachable _ | .tooLong _ _ reachable _ => reachable

theorem liveR_onPushed {s : State H} (hs : Live s) (group : ChannelGroup H) (source : H) (hg : group.reach = true) :
    LiveR s (s.onPushed group source) := by
  have hown := own_get hs group.channel
  have hc' : Inh s group.channel (if (s.get group.channel).excluded then
      { s.get group.channel with excluded := false, wantPoll := true } else s.get group.channel) ∧
      (∀ r, (if (s.get group.channel).excluded then
      { s.get group.channel with excluded := false, wantPoll := true } else s.get group.channel).running = some r →
        (if (s.get group.channel).excluded then
      { s.get group.channel with excluded := false, wantPoll := true } else s.get group.channel).viewTimer ≠
        some r.token) := by
    split
    · exact ⟨fun t ht => ht, hown⟩
    · exact ⟨fun t ht => ht, hown⟩
  unfold State.onPushed
  dsimp only
  generalize (if (s.get group.channel).excluded then
      { s.get group.channel with excluded := false, wantPoll := true } else s.get group.channel) = c at hc'
  cases group with
  | updates ch stored reachable records =>
    exact liveR_next hs (fun t ht => hc'.1 t ht) (fun r h => hc'.2 r h) hg
  | tooLong ch stored reachable pts =>
    exact liveR_next hs (fun t ht => hc'.1 t ht) (fun r h => hc'.2 r h) hg

theorem liveR_askReset {s : State H} (hs : Live s) (id : ChannelId) : LiveR s (s.askReset id) := by
  unfold State.askReset
  dsimp only
  split
  · exact liveR_none hs
  · exact liveR_next hs (fun t ht => ht) (fun r h => own_get hs id r h) (calm_get hs id).reach

theorem liveR_onResetAsked {s : State H} (hs : Live s) (ids : List ChannelId) (fromAccount : Bool) :
    LiveR s (s.onResetAsked ids fromAccount) := by
  have hfold : ∀ (l : List ChannelId) (acc : Stepped H), LiveR s acc →
      LiveR s (l.foldl (fun acc id => acc.andThen (·.askReset id)) acc) := by
    intro l; induction l with
    | nil => intro acc h; exact h
    | cons x xs ih => intro acc h; exact ih _ (liveR_andThen h (liveR_askReset h.1 x))
  have h0 : ∀ aa : List ChannelId, LiveR s (Stepped.none ({ s with accountAsked := aa } : State H)) :=
    fun aa => ⟨live_congr hs rfl rfl, Nat.le_refl _⟩
  have hpush : ∀ (r : Stepped H) (e : Effect H), LiveR s r → LiveR s { r with effects := r.effects.push e } :=
    fun _ _ h => h
  simp only [State.onResetAsked]
  by_cases hb : (fromAccount && (s.accountAsked ++ (if fromAccount then ids.eraseDups.filter (fun id => !(s.get id).excluded)
      else [])).eraseDups.isEmpty) = true
  · simp only [hb, ↓reduceIte]; exact hpush _ _ (hfold _ _ (h0 _))
  · simp only [hb, ↓reduceIte]; exact hfold _ _ (h0 _)

theorem liveR_step {s : State H} (hs : Live s) (i : Input H)
    (hreach : ∀ group source, i = .pushed group source → group.reach = true) : LiveR s (s.step i) := by
  have getI : ∀ id, Inh s id (s.get id) := inh_get s
  cases i with
  | pushed group source => exact liveR_onPushed hs group source (hreach group source rfl)
  | resetAsked ids fromAccount => exact liveR_onResetAsked hs ids fromAccount
  | sighted id =>
    simp only [State.step, State.onSighted]
    split
    · exact liveR_next hs (fun t ht => ht) (own_get hs id) (calm_get hs id).reach
    · exact liveR_none hs
  | watched id =>
    simp only [State.step]
    split
    · simp only [State.onWatched]
      split
      · exact liveR_viewTimer (c := { s.get id with watchers := (s.get id).watchers + 1 }) hs (fun t ht => ht)
          (own_get hs id) ⟨(calm_get hs id).settled, (calm_get hs id).reach⟩ _
      · exact liveR_set (c := { s.get id with watchers := (s.get id).watchers + 1 }) hs (fun t ht => ht) (own_get hs id)
          ⟨(calm_get hs id).settled, (calm_get hs id).reach⟩
    · exact liveR_none hs
  | unwatched id =>
    simp only [State.step]
    split
    · simp only [State.onUnwatched]
      refine liveR_set hs (fun t ht => ?_) (fun r h => ?_) ⟨(calm_get hs id).settled, (calm_get hs id).reach⟩
      · simp only [Channel.awaits, Bool.or_eq_true, beq_iff_eq] at ht ⊢
        rcases ht with ht | ht
        · exact .inl ht
        · right; split at ht
          · simp at ht
          · exact ht
      · have := own_get hs id r h
        split
        · simp
        · exact this
    · exact liveR_none hs
  | opened id =>
    simp only [State.step]
    split
    · simp only [State.onOpened]
      exact liveR_next hs (fun t ht => ht) (own_get hs id) (calm_get hs id).reach
    · exact liveR_none hs
  | storeChanged id st =>
    simp only [State.step, State.onStoreChanged]
    split
    · exact liveR_none hs
    · exact liveR_next hs (fun t ht => ht) (own_get hs id) (calm_get hs id).reach
  | stateRead t st =>
    simp only [State.step]
    split
    · rename_i id c ha
      obtain ⟨hv, hr, _, _⟩ := entry_facts hs (awaiting_mem ha).1
      split
      · split
        · exact liveR_onStateRead hs hv hr _ _
        · exact liveR_none hs
      · exact liveR_none hs
    · exact liveR_none hs
  | answered t req a =>
    simp only [State.step]
    split
    · rename_i id c ha
      obtain ⟨hv, hr, _, _⟩ := entry_facts hs (awaiting_mem ha).1
      split
      · split
        · exact liveR_onAnswer hs hv hr _ _ _ _
        · exact liveR_none hs
      · exact liveR_none hs
    · exact liveR_none hs
  | committed t r =>
    simp only [State.step]
    split
    · rename_i id c ha
      obtain ⟨hv, hr, _, _⟩ := entry_facts hs (awaiting_mem ha).1
      split
      · split
        · exact liveR_onCommitted hs hv hr _ _ _
        · exact liveR_none hs
      · exact liveR_none hs
    · exact liveR_none hs
  | timerFired t =>
    simp only [State.step]
    split
    · rename_i id c ha
      exact liveR_onTimerFired hs (awaiting_mem ha).1 t
    · exact liveR_none hs

theorem live_initial (p : Policy) : Live (initial p : State H) :=
  ⟨by simp [initial], fun e h => by simp [initial] at h, fun e h => by simp [initial] at h,
    fun e h => by simp [initial] at h, fun e h => by simp [initial] at h⟩

end SyncCore.Channels
