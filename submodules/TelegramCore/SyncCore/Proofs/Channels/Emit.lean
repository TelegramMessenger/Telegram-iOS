import Proofs.Channels.Live

/-! What a channel step does to the tokens its channels await (M3 Task 4): every token an entry awaits afterwards, in
its role (a running stage's kind, or the view timer), it awaited before (and the step's input did not carry it), or it
is fresh and the step emitted its effect; and every effect the step emits with a token is awaited, in its kind, by an
entry afterwards (`emit_step`). With `Live`, the world's channel invariant reads this to know that a busy channel's
item is on its way and that every item's channel awaits it in its kind. -/

namespace SyncCore.Channels

variable {H : Type}

/-- An item's kind: a read, a request (with what it asks), a timer, a commit. -/
inductive Cls where
  | read
  | req (r : Request)
  | timer
  | commit
  deriving DecidableEq

def Running.cls : Running → Cls
  | .read .. => .read
  | .request _ r _ _ => .req r
  | .retry .. => .timer
  | .commit .. => .commit

def _root_.SyncCore.Channels.Effect.item? : Effect H → Option (Token × Cls)
  | .readState t _ => some (t, .read)
  | .send t r => some (t, .req r)
  | .commit t _ => some (t, .commit)
  | .startTimer t _ => some (t, .timer)
  | .resetsSettled => none

def _root_.SyncCore.Channels.Input.item? : Input H → Option (Token × Cls)
  | .stateRead t _ => some (t, .read)
  | .answered t r _ => some (t, .req r)
  | .committed t _ => some (t, .commit)
  | .timerFired t => some (t, .timer)
  | _ => none

/-- The channel awaits the item's token in its kind. -/
def Matches (c : Channel H) (x : Token × Cls) : Prop :=
  (∃ ρ, c.running = some ρ ∧ ρ.token = x.1 ∧ ρ.cls = x.2) ∨ (c.viewTimer = some x.1 ∧ x.2 = .timer)

/-- The tokens a step's effects carry, with their kinds. -/
def items (r : Stepped H) : List (Token × Cls) := r.effects.toList.filterMap Effect.item?

/-- A run that continues a partial difference writes a plan that moves the pts (the measure's continuation is paid
by that move). -/
def AfterOk (p : WritePlan H) (after : After) : Prop :=
  after = .difference true → (p.guard.map (·.pts)).getD 0 < p.state.pts

/-- What a step from `s` taking an input that carries `k` (if any) does to the awaited tokens: a running stage
afterwards ran before (and was not the input's) or is fresh with its effect emitted; a view timer was there before or
is fresh with its timer emitted; every emitted item is awaited afterwards in its kind. -/
structure Emit (s : State H) (k : Option (Token × Cls)) (r : Stepped H) : Prop where
  run : ∀ e' ∈ r.state.channels, ∀ ρ, e'.2.running = some ρ →
    (ρ.token.n < s.nextToken ∧ (∃ e ∈ s.channels, e.1 = e'.1 ∧ e.2.running = some ρ) ∧
      ∀ y, k = some y → y.1 ≠ ρ.token) ∨ (s.nextToken ≤ ρ.token.n ∧ (ρ.token, ρ.cls) ∈ items r)
  view : ∀ e' ∈ r.state.channels, ∀ t, e'.2.viewTimer = some t →
    (t.n < s.nextToken ∧ ∃ e ∈ s.channels, e.1 = e'.1 ∧ e.2.viewTimer = some t) ∨
      (s.nextToken ≤ t.n ∧ (t, Cls.timer) ∈ items r)
  effs : ∀ x ∈ items r, s.nextToken ≤ x.1.n ∧ ∃ e' ∈ r.state.channels, Matches e'.2 x
  /-- A read goes to the channel whose entry awaits it. -/
  reads : ∀ t ch, Effect.readState t ch ∈ r.effects → ∃ e' ∈ r.state.channels, e'.1 = ch ∧ Matches e'.2 (t, .read)
  /-- A commit goes to its plan's channel, whose entry runs it with the plan's state. -/
  commits : ∀ t p, Effect.commit t p ∈ r.effects → ∃ e' ∈ r.state.channels, e'.1 = p.channel ∧
    ∃ after, e'.2.running = some (.commit t p.state after) ∧ AfterOk p after

/-- The new entry has at least the old entry's roles. -/
def Ext (old new : Channel H) : Prop :=
  (∀ ρ, old.running = some ρ → new.running = some ρ) ∧ (∀ t, old.viewTimer = some t → new.viewTimer = some t)

/-- Every entry keeps its roles (a step that consumes nothing). -/
def Preserves (s : State H) (r : Stepped H) : Prop :=
  ∀ e ∈ s.channels, ∃ e' ∈ r.state.channels, e'.1 = e.1 ∧ Ext e.2 e'.2

theorem matches_ext {old new : Channel H} (h : Ext old new) {x : Token × Cls} (hm : Matches old x) : Matches new x := by
  rcases hm with ⟨ρ, h1, h2, h3⟩ | ⟨h1, h2⟩
  · exact .inl ⟨ρ, h.1 ρ h1, h2, h3⟩
  · exact .inr ⟨h.2 _ h1, h2⟩

theorem matches_awaits {c : Channel H} {x : Token × Cls} (h : Matches c x) : c.awaits x.1 = true := by
  rcases h with ⟨ρ, h1, h2, -⟩ | ⟨h1, -⟩
  · simp [Channel.awaits, h1, h2]
  · simp [Channel.awaits, h1]

/-! ### Building blocks -/

/-- The entry `c` for `id` keeps at most the roles the state's entry has. -/
def Sub (s : State H) (id : ChannelId) (c : Channel H) : Prop :=
  (c.running = none ∨ c.running = (s.get id).running) ∧ (c.viewTimer = none ∨ c.viewTimer = (s.get id).viewTimer)

/-- Only the channel `id` may run with the consumed token. -/
def Cons (s : State H) (k : Option (Token × Cls)) (id : ChannelId) : Prop :=
  ∀ y, k = some y → ∀ e ∈ s.channels, ∀ ρ, e.2.running = some ρ → ρ.token = y.1 → e.1 = id

theorem items_none (s : State H) : items (Stepped.none s) = [] := rfl

theorem items_andThen (r : Stepped H) (next : State H → Stepped H) :
    items (r.andThen next) = items r ++ items (next r.state) := by
  simp [items, Stepped.andThen, List.filterMap_append]

theorem mem_of_get_running {s : State H} {id : ChannelId} {ρ : Running} (h : (s.get id).running = some ρ) :
    (id, s.get id) ∈ s.channels := by
  unfold State.get at h ⊢
  cases hl : s.channels.lookup id with
  | none => rw [hl] at h; simp at h
  | some c => simp only [Option.getD_some]; exact mem_of_lookup hl

theorem mem_of_get_view {s : State H} {id : ChannelId} {t : Token} (h : (s.get id).viewTimer = some t) :
    (id, s.get id) ∈ s.channels := by
  unfold State.get at h ⊢
  cases hl : s.channels.lookup id with
  | none => rw [hl] at h; simp at h
  | some c => simp only [Option.getD_some]; exact mem_of_lookup hl

theorem set_cases {s : State H} {id : ChannelId} {c : Channel H} {n : Nat} {e : ChannelId × Channel H}
    (he : e ∈ (({ s with nextToken := n } : State H).set id c).channels) : e = (id, c) ∨ (e ∈ s.channels ∧ e.1 ≠ id) := by
  simp only [State.set, List.mem_cons, List.mem_filter, bne_iff_ne, ne_eq] at he
  rcases he with rfl | ⟨he, hne⟩
  · exact .inl rfl
  · exact .inr ⟨he, hne⟩

theorem running_lt {s : State H} (hs : Live s) {e : ChannelId × Channel H} (he : e ∈ s.channels) {ρ : Running}
    (h : e.2.running = some ρ) : ρ.token.n < s.nextToken :=
  hs.lt e he _ (by simp [Channel.awaits, h])

theorem view_lt {s : State H} (hs : Live s) {e : ChannelId × Channel H} (he : e ∈ s.channels) {t : Token}
    (h : e.2.viewTimer = some t) : t.n < s.nextToken :=
  hs.lt e he _ (by simp [Channel.awaits, h])

/-- An entry other than `id` keeps its running stage, which is not the consumed one. -/
theorem other_run {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} (hcons : Cons s k id)
    {e : ChannelId × Channel H} (he : e ∈ s.channels) (hne : e.1 ≠ id) {ρ : Running} (h : e.2.running = some ρ) :
    ρ.token.n < s.nextToken ∧ (∃ e' ∈ s.channels, e'.1 = e.1 ∧ e'.2.running = some ρ) ∧ ∀ y, k = some y → y.1 ≠ ρ.token :=
  ⟨running_lt hs he h, ⟨e, he, rfl, h⟩, fun y hy heq => hne (hcons y hy e he ρ h heq.symm)⟩

theorem emit_none {s : State H} (hs : Live s) {k : Option (Token × Cls)}
    (h0 : ∀ y, k = some y → ∀ e ∈ s.channels, ∀ ρ, e.2.running = some ρ → ρ.token ≠ y.1) :
    Emit s k (Stepped.none s) :=
  ⟨fun e he ρ h => .inl ⟨running_lt hs he h, ⟨e, he, rfl, h⟩, fun y hy heq => h0 y hy e he ρ h heq.symm⟩,
    fun e he t h => .inl ⟨view_lt hs he h, e, he, rfl, h⟩, fun x hx => by simp [items_none] at hx,
    fun t ch h => by simp [Stepped.none] at h, fun t p h => by simp [Stepped.none] at h⟩

/-- The entry `c` for `id`: its running stage and view timer are the old entry's (or none). -/
theorem emit_set {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    (hsub : Sub s id c) (hcons : Cons s k id) (hcr : ∀ ρ y, c.running = some ρ → k = some y → ρ.token ≠ y.1) :
    Emit s k (Stepped.none (s.set id c)) := by
  refine ⟨fun e he ρ h => ?_, fun e he t h => ?_, fun x hx => by simp [items_none] at hx,
    fun t ch h => by simp [Stepped.none] at h, fun t p h => by simp [Stepped.none] at h⟩
  · rcases set_cases (n := s.nextToken) he with rfl | ⟨he, hne⟩
    · rcases hsub.1 with h' | h'
      · rw [h'] at h; cases h
      · rw [h'] at h
        have hm := mem_of_get_running h
        exact .inl ⟨running_lt hs hm h, ⟨_, hm, rfl, h⟩, fun y hy heq => hcr ρ y (h' ▸ h) hy heq.symm⟩
    · exact .inl (other_run hs hcons he hne h)
  · rcases set_cases (n := s.nextToken) he with rfl | ⟨he, _⟩
    · rcases hsub.2 with h' | h'
      · rw [h'] at h; cases h
      · rw [h'] at h
        have hm := mem_of_get_view h
        exact .inl ⟨view_lt hs hm h, _, hm, rfl, h⟩
    · exact .inl ⟨view_lt hs he h, e, he, rfl, h⟩

theorem emit_run {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    {running : Token → Running} {effect : Token → Effect H}
    (hview : c.viewTimer = none ∨ c.viewTimer = (s.get id).viewTimer) (hcons : Cons s k id)
    (htok : (running s.token).token = s.token)
    (heff : (effect s.token).item? = some ((running s.token).token, (running s.token).cls))
    (hread : ∀ t ch, effect s.token = .readState t ch → ch = id ∧ (running s.token).cls = .read)
    (hcommit : ∀ t p, effect s.token = .commit t p → p.channel = id ∧
      ∃ after, running s.token = .commit t p.state after ∧ AfterOk p after) :
    Emit s k (s.run id c running effect) := by
  have hitems : items (s.run id c running effect) = [((running s.token).token, (running s.token).cls)] := by
    simp [items, State.run, heff]
  refine ⟨fun e he ρ h => ?_, fun e he t h => ?_, fun x hx => ?_, fun t ch h => ?_, fun t p h => ?_⟩
  · rcases set_cases he with rfl | ⟨he, hne⟩
    · simp only [Option.some.injEq] at h; subst h
      refine .inr ⟨by rw [htok]; simp [State.token], by rw [hitems]; simp⟩
    · exact .inl (other_run hs hcons he hne h)
  · rcases set_cases he with rfl | ⟨he, _⟩
    · have h' : c.viewTimer = some t := h
      rcases hview with hv | hv
      · rw [hv] at h'; cases h'
      · rw [hv] at h'
        have hm := mem_of_get_view h'
        exact .inl ⟨view_lt hs hm h', _, hm, rfl, h'⟩
    · exact .inl ⟨view_lt hs he h, e, he, rfl, h⟩
  · rw [hitems] at hx; simp only [List.mem_singleton] at hx; subst hx
    refine ⟨by rw [htok]; simp [State.token], (id, { c with running := some (running s.token) }), ?_, .inl ⟨_, rfl, rfl, rfl⟩⟩
    simp [State.run, State.set]
  · have he : effect s.token = .readState t ch := by
      have h' := h; simp only [State.run, List.mem_singleton, Array.mem_toArray] at h'; exact h'.symm
    obtain ⟨rfl, hcls⟩ := hread t ch he
    have ht : t = s.token := by
      have := heff; rw [he] at this; simp only [Effect.item?, Option.some.injEq, Prod.mk.injEq] at this
      rw [this.1, htok]
    subst ht
    exact ⟨(ch, { c with running := some (running s.token) }), by simp [State.run, State.set], rfl,
      .inl ⟨_, rfl, htok, hcls⟩⟩
  · have he : effect s.token = .commit t p := by
      have h' := h; simp only [State.run, List.mem_singleton, Array.mem_toArray] at h'; exact h'.symm
    obtain ⟨hch, after, hrun, hok⟩ := hcommit t p he
    exact ⟨(id, { c with running := some (running s.token) }), by simp [State.run, State.set], hch.symm, after,
      by simp [hrun], hok⟩

theorem emit_andThen {s : State H} {k : Option (Token × Cls)} {r : Stepped H} {next : State H → Stepped H}
    (h1 : Emit s k r) (l1 : s.nextToken ≤ r.state.nextToken) (h2 : Emit r.state none (next r.state))
    (p2 : Preserves r.state (next r.state)) : Emit s k (r.andThen next) := by
  refine ⟨fun e he ρ h => ?_, fun e he t h => ?_, fun x hx => ?_, fun t ch h => ?_, fun t p h => ?_⟩
  · rcases h2.run e he ρ h with ⟨_, ⟨e1, he1, hid1, h1r⟩, _⟩ | ⟨hle, hm⟩
    · rcases h1.run e1 he1 ρ h1r with ⟨a, ⟨e0, he0, hid0, hr0⟩, c⟩ | ⟨hle, hm⟩
      · exact .inl ⟨a, ⟨e0, he0, hid0.trans hid1, hr0⟩, c⟩
      · exact .inr ⟨hle, by rw [items_andThen]; exact List.mem_append_left _ hm⟩
    · exact .inr ⟨Nat.le_trans l1 hle, by rw [items_andThen]; exact List.mem_append_right _ hm⟩
  · rcases h2.view e he t h with ⟨_, e1, he1, hid1, h1v⟩ | ⟨hle, hm⟩
    · rcases h1.view e1 he1 t h1v with ⟨a, e0, he0, hid0, hv0⟩ | ⟨hle, hm⟩
      · exact .inl ⟨a, e0, he0, hid0.trans hid1, hv0⟩
      · exact .inr ⟨hle, by rw [items_andThen]; exact List.mem_append_left _ hm⟩
    · exact .inr ⟨Nat.le_trans l1 hle, by rw [items_andThen]; exact List.mem_append_right _ hm⟩
  · rw [items_andThen] at hx
    rcases List.mem_append.mp hx with hx | hx
    · obtain ⟨hle, e1, he1, hm⟩ := h1.effs x hx
      obtain ⟨e', he', _, hx'⟩ := p2 e1 he1
      exact ⟨hle, e', he', matches_ext hx' hm⟩
    · obtain ⟨hle, e', he', hm'⟩ := h2.effs x hx
      exact ⟨Nat.le_trans l1 hle, e', he', hm'⟩
  · simp only [Stepped.andThen, Array.mem_append] at h
    rcases h with h | h
    · obtain ⟨e1, he1, hid1, hm1⟩ := h1.reads t ch h
      obtain ⟨e', he', hid', hx'⟩ := p2 e1 he1
      exact ⟨e', he', hid'.trans hid1, matches_ext hx' hm1⟩
    · exact h2.reads t ch h
  · simp only [Stepped.andThen, Array.mem_append] at h
    rcases h with h | h
    · obtain ⟨e1, he1, hid1, after, hr1, hok⟩ := h1.commits t p h
      obtain ⟨e', he', hid', hx'⟩ := p2 e1 he1
      exact ⟨e', he', hid'.trans hid1, after, hx'.1 _ hr1, hok⟩
    · exact h2.commits t p h

theorem emit_congr {s : State H} {k : Option (Token × Cls)} {r r' : Stepped H} (h : Emit s k r)
    (hc : r'.state.channels = r.state.channels) (hi : items r' = items r)
    (hr : ∀ t ch, Effect.readState t ch ∈ r'.effects → Effect.readState t ch ∈ r.effects)
    (hcm : ∀ t p, Effect.commit t p ∈ r'.effects → Effect.commit t p ∈ r.effects) : Emit s k r' :=
  ⟨fun e he ρ hr => by rw [hi]; exact h.run e (hc ▸ he) ρ hr, fun e he t hv => by rw [hi]; exact h.view e (hc ▸ he) t hv,
    fun x hx => by rw [hi] at hx; obtain ⟨a, e, he, hm⟩ := h.effs x hx; exact ⟨a, e, hc ▸ he, hm⟩,
    fun t ch h' => by obtain ⟨e, he, hid, hm⟩ := h.reads t ch (hr t ch h'); exact ⟨e, hc ▸ he, hid, hm⟩,
    fun t p h' => by obtain ⟨e, he, hid, hm⟩ := h.commits t p (hcm t p h'); exact ⟨e, hc ▸ he, hid, hm⟩⟩

theorem emit_base {s s' : State H} {k : Option (Token × Cls)} {r : Stepped H} (h : Emit s' k r)
    (hc : s'.channels = s.channels) (hn : s'.nextToken = s.nextToken) : Emit s k r :=
  ⟨fun e he ρ hr => by
    rcases h.run e he ρ hr with ⟨a, b, c⟩ | ⟨a, b⟩
    · exact .inl ⟨hn ▸ a, hc ▸ b, c⟩
    · exact .inr ⟨hn ▸ a, b⟩,
   fun e he t hv => by
    rcases h.view e he t hv with ⟨a, b⟩ | ⟨a, b⟩
    · exact .inl ⟨hn ▸ a, hc ▸ b⟩
    · exact .inr ⟨hn ▸ a, b⟩,
   fun x hx => by obtain ⟨a, b⟩ := h.effs x hx; exact ⟨hn ▸ a, b⟩, h.reads, h.commits⟩

theorem preserves_set {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} {n : Nat} {r : Stepped H}
    (hr : r.state.channels = (({ s with nextToken := n } : State H).set id c).channels) (hext : Ext (s.get id) c) :
    Preserves s r := by
  intro e he
  by_cases hid : e.1 = id
  · have hg : s.get id = e.2 := by
      have := get_of_mem hs (show (e.1, e.2) ∈ s.channels from he); rw [hid] at this; exact this
    refine ⟨(id, c), by rw [hr]; simp [State.set], hid.symm, hg ▸ hext⟩
  · refine ⟨e, by rw [hr]; simp [State.set, he, hid], rfl, fun ρ h => h, fun t h => h⟩

theorem preserves_trans {s : State H} {r : Stepped H} {next : State H → Stepped H} (h1 : Preserves s r)
    (h2 : Preserves r.state (next r.state)) : Preserves s (r.andThen next) := by
  intro e he
  obtain ⟨e1, he1, hid1, x1⟩ := h1 e he
  obtain ⟨e', he', hid', x'⟩ := h2 e1 he1
  exact ⟨e', he', hid'.trans hid1, fun ρ h => x'.1 _ (x1.1 _ h), fun t h => x'.2 _ (x1.2 _ h)⟩

theorem settle_items (s : State H) (id : ChannelId) : items (s.settle id) = [] := by
  unfold State.settle; split
  · dsimp only; split <;> rfl
  · rfl

theorem preserves_settle (s : State H) (id : ChannelId) : Preserves s (s.settle id) := by
  intro e he; exact ⟨e, by rw [(settle_channels s id).1]; exact he, rfl, fun ρ h => h, fun t h => h⟩

theorem settle_noRead (s : State H) (id : ChannelId) (t : Token) (ch : ChannelId) :
    Effect.readState t ch ∉ (s.settle id).effects := by
  unfold State.settle; split
  · dsimp only; split <;> simp
  · simp [Stepped.none]

theorem settle_noCommit (s : State H) (id : ChannelId) (t : Token) (p : WritePlan H) :
    Effect.commit t p ∉ (s.settle id).effects := by
  unfold State.settle; split
  · dsimp only; split <;> simp
  · simp [Stepped.none]

theorem emit_settle {s : State H} (hs : Live s) (id : ChannelId) : Emit s none (s.settle id) :=
  emit_congr (emit_none (k := none) hs (fun y hy => by cases hy)) (settle_channels s id).1 (settle_items s id)
    (fun t ch h => absurd h (settle_noRead s id t ch)) (fun t p h => absurd h (settle_noCommit s id t p))

/-! ### `next` and what it calls -/

theorem item_readState (t : Token) (id : ChannelId) :
    (Effect.readState t id : Effect H).item? = some (t, Cls.read) := rfl

/-- What `next` and its parts may assume of the entry they are given: the old entry's view timer (or none), no
running stage, and only `id` runs with the consumed token. -/
structure NextPre (s : State H) (k : Option (Token × Cls)) (id : ChannelId) (c : Channel H) : Prop where
  live : Live s
  view : c.viewTimer = none ∨ c.viewTimer = (s.get id).viewTimer
  cons : Cons s k id

theorem emit_viewTimer {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} (P : NextPre s k id c)
    (hidle : c.running = none) (m : Nat) : Emit s k (s.viewTimer id c m) := by
  unfold State.viewTimer
  split
  · refine ⟨fun e he ρ h => ?_, fun e he t h => ?_, fun x hx => ?_, fun t ch h => by simp at h,
      fun t p h => by simp at h⟩
    · rcases set_cases he with rfl | ⟨he, hne⟩
      · simp [hidle] at h
      · exact .inl (other_run P.live P.cons he hne h)
    · rcases set_cases he with rfl | ⟨he, _⟩
      · simp only [Option.some.injEq] at h; subst h
        exact .inr ⟨by simp [State.token], by simp [items, Effect.item?]⟩
      · exact .inl ⟨view_lt P.live he h, e, he, rfl, h⟩
    · simp [items, Effect.item?] at hx
      subst hx
      exact ⟨by simp [State.token], (id, { c with viewTimer := some s.token }), by simp [State.set],
        .inr ⟨rfl, rfl⟩⟩
  · exact emit_set P.live ⟨.inl hidle, P.view⟩ P.cons (fun ρ y h => by simp [hidle] at h)

theorem emit_poll {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} (P : NextPre s k id c) :
    Emit s k (s.poll id c) :=
  emit_run P.live P.view P.cons rfl rfl (fun t ch h => by first | (cases h; done) | (cases h; exact ⟨rfl, rfl⟩))
    (fun t p h => by first | (cases h; done) | (cases h; exact ⟨hp, _, rfl⟩))

theorem emit_reset {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} (P : NextPre s k id c) :
    Emit s k (s.reset id c) :=
  emit_run P.live P.view P.cons rfl rfl (fun t ch h => by first | (cases h; done) | (cases h; exact ⟨rfl, rfl⟩))
    (fun t p h => by first | (cases h; done) | (cases h; exact ⟨hp, _, rfl⟩))

theorem emit_commit {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} (P : NextPre s k id c)
    (p : WritePlan H) (a : After) (hp : p.channel = id) (ha : AfterOk p a) : Emit s k (s.commit id c p a) :=
  emit_run P.live P.view P.cons rfl rfl (fun t ch h => by first | (cases h; done) | (cases h; exact ⟨rfl, rfl⟩))
    (fun t p h => by first | (cases h; done) | (cases h; exact ⟨hp, _, rfl, ha⟩))

theorem emit_send {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} (P : NextPre s k id c)
    (req : Request) (b : Option ChannelState) (f : Nat) : Emit s k (s.send id c req b f) :=
  emit_run P.live P.view P.cons rfl rfl (fun t ch h => by first | (cases h; done) | (cases h; exact ⟨rfl, rfl⟩))
    (fun t p h => by first | (cases h; done) | (cases h; exact ⟨hp, _, rfl⟩))

theorem emit_retry {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} (P : NextPre s k id c)
    (req : Request) (b : Option ChannelState) (f : Nat) : Emit s k (s.retry id c req b f) :=
  emit_run P.live P.view P.cons rfl rfl (fun t ch h => by first | (cases h; done) | (cases h; exact ⟨rfl, rfl⟩))
    (fun t p h => by first | (cases h; done) | (cases h; exact ⟨hp, _, rfl⟩))

theorem nextPre_with {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c c' : Channel H} (P : NextPre s k id c)
    (hv : c'.viewTimer = c.viewTimer) : NextPre s k id c' := ⟨P.live, hv ▸ P.view, P.cons⟩

theorem emit_pollOrWait {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} (P : NextPre s k id c)
    (hidle : c.running = none) : Emit s k (s.pollOrWait id c) := by
  unfold State.pollOrWait
  split
  · exact emit_poll P
  · exact emit_viewTimer (nextPre_with (c' := { c with wantPoll := false, viewWant := false }) P rfl) hidle _

theorem emit_sequenceHeld {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    (P : NextPre s k id c) (hidle : c.running = none) : Emit s k (s.sequenceHeld id c) := by
  unfold State.sequenceHeld
  split
  · exact emit_pollOrWait (nextPre_with (c' := { c with held := #[], sources := #[], wantPoll := true }) P rfl) hidle
  · dsimp only
    split
    · refine emit_pollOrWait (nextPre_with P ?_) ?_
      · rfl
      · exact hidle
    · exact emit_commit (nextPre_with (c' := { c with held := #[], sources := #[] }) P rfl) _ _ rfl (by simp [AfterOk])

/-- `next` on an entry whose running stage (if any) is the old entry's and not the consumed one. -/
theorem emit_next {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} (P : NextPre s k id c)
    (hrun : c.running = none ∨ c.running = (s.get id).running)
    (hcr : ∀ ρ y, c.running = some ρ → k = some y → ρ.token ≠ y.1) : Emit s k (s.next id c) := by
  unfold State.next
  split
  · exact emit_set P.live ⟨hrun, P.view⟩ P.cons hcr
  · rename_i hidle
    have hidle' : c.running = none := by simpa [Channel.idle] using hidle
    split
    · have h1 := emit_set (c := { c with held := #[], sources := #[], wantPoll := false, wantReset := false }) P.live
        ⟨.inl hidle', P.view⟩ P.cons (fun ρ y h => by simp [hidle'] at h)
      exact emit_congr h1 (settle_channels _ id).1 (settle_items _ id) (fun t ch h => absurd h (settle_noRead _ id t ch))
        (fun t p h => absurd h (settle_noCommit _ id t p))
    split
    · exact emit_reset P
    split
    · exact emit_sequenceHeld P hidle'
    · exact emit_pollOrWait P hidle'

theorem preserves_run {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H} {running : Token → Running}
    {effect : Token → Effect H} (hidle : (s.get id).running = none) (hv : c.viewTimer = (s.get id).viewTimer) :
    Preserves s (s.run id c running effect) :=
  preserves_set hs rfl ⟨fun ρ h => (by rw [hidle] at h; cases h), fun t h => (by rw [← hv] at h; exact h)⟩

theorem preserves_viewTimer {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hidle : (s.get id).running = none) (hv : c.viewTimer = (s.get id).viewTimer) (m : Nat) :
    Preserves s (s.viewTimer id c m) := by
  unfold State.viewTimer; split
  · rename_i hc
    have hn : c.viewTimer = none := by simp only [Bool.and_eq_true, Option.isNone_iff_eq_none] at hc; exact hc.1.1.2
    exact preserves_set hs rfl ⟨fun ρ h => (by rw [hidle] at h; cases h), fun t h => (by rw [← hv, hn] at h; cases h)⟩
  · exact preserves_set (n := s.nextToken) hs rfl ⟨fun ρ h => (by rw [hidle] at h; cases h),
      fun t h => (by rw [← hv] at h; exact h)⟩

theorem preserves_pollOrWait {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hidle : (s.get id).running = none) (hv : c.viewTimer = (s.get id).viewTimer) : Preserves s (s.pollOrWait id c) := by
  unfold State.pollOrWait; split
  · exact preserves_run hs hidle hv
  · exact preserves_viewTimer (c := { c with wantPoll := false, viewWant := false }) hs hidle hv _

theorem preserves_sequenceHeld {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hidle : (s.get id).running = none) (hv : c.viewTimer = (s.get id).viewTimer) :
    Preserves s (s.sequenceHeld id c) := by
  unfold State.sequenceHeld
  split
  · exact preserves_pollOrWait hs hidle hv
  · dsimp only; split
    · exact preserves_pollOrWait hs hidle hv
    · exact preserves_run hs hidle hv

/-- `next` on the entry itself (with other wants): every role is kept. -/
theorem preserves_next {s : State H} (hs : Live s) {id : ChannelId} {c : Channel H}
    (hrun : c.running = (s.get id).running) (hv : c.viewTimer = (s.get id).viewTimer) : Preserves s (s.next id c) := by
  have hext : Ext (s.get id) c := ⟨fun ρ h => (hrun ▸ h), fun t h => (hv ▸ h)⟩
  unfold State.next
  split
  · exact preserves_set (n := s.nextToken) hs rfl hext
  · rename_i hidle
    have hidle' : (s.get id).running = none := by rw [← hrun]; simpa [Channel.idle] using hidle
    split
    · exact preserves_set (n := s.nextToken) hs (settle_channels _ id).1 ⟨fun ρ h => (by rw [hidle'] at h; cases h),
        fun t h => (by rw [← hv] at h; exact h)⟩
    split
    · exact preserves_run hs hidle' hv
    split
    · exact preserves_sequenceHeld hs hidle' hv
    · exact preserves_pollOrWait hs hidle' hv

/-! ### The inputs -/

/-- An input's item, if a channel awaits its token, is of the kind the channel awaits it in. -/
def Pre (s : State H) (i : Input H) : Prop :=
  ∀ y, i.item? = some y → ∀ e ∈ s.channels, e.2.awaits y.1 = true → Matches e.2 y

theorem cons_none (s : State H) (id : ChannelId) : Cons s none id := fun y hy => by cases hy

/-- The channel that awaits the input's token is the only one that runs with it. -/
theorem cons_awaiting {s : State H} (hs : Live s) {t : Token} {id : ChannelId} {c : Channel H}
    (ha : s.awaiting t = some (id, c)) (κ : Cls) : Cons s (some (t, κ)) id := by
  intro y hy e he ρ hr htok
  simp only [Option.some.injEq] at hy; subst hy
  obtain ⟨hm, haw⟩ := awaiting_mem ha
  exact hs.uniq e he (id, c) hm _ (by simp [Channel.awaits, hr, htok]) haw

theorem nextPre_awaiting {s : State H} (hs : Live s) {t : Token} {id : ChannelId} {c : Channel H}
    (ha : s.awaiting t = some (id, c)) (κ : Cls) (c' : Channel H) (hv : c'.viewTimer = none ∨ c'.viewTimer = c.viewTimer) :
    NextPre s (some (t, κ)) id c' := by
  have hg := get_of_mem hs (awaiting_mem ha).1
  exact ⟨hs, by rw [hg]; exact hv, cons_awaiting hs ha κ⟩

/-- Nobody runs with a token nobody awaits. -/
theorem none_of_unawaited {s : State H} {k : Option (Token × Cls)}
    (h : ∀ y, k = some y → ∀ e ∈ s.channels, e.2.awaits y.1 = false) :
    ∀ y, k = some y → ∀ e ∈ s.channels, ∀ ρ, e.2.running = some ρ → ρ.token ≠ y.1 := by
  intro y hy e he ρ hr htok
  have := h y hy e he
  simp [Channel.awaits, hr, htok] at this

theorem unawaited_of_none {s : State H} {t : Token} (ha : s.awaiting t = none) :
    ∀ e ∈ s.channels, e.2.awaits t = false := by
  intro e he
  unfold State.awaiting at ha
  simpa using List.find?_eq_none.mp ha e he

/-- The channel that awaits the input's token, when the step ignores the input (it does not run with that token, or
the input is not its kind), runs with another token. -/
theorem emit_ignored {s : State H} (hs : Live s) {t : Token} {id : ChannelId} {c : Channel H}
    (ha : s.awaiting t = some (id, c)) (κ : Cls) (hc : ∀ ρ, c.running = some ρ → ρ.token ≠ t) :
    Emit s (some (t, κ)) (Stepped.none s) := by
  refine emit_none hs fun y hy e he ρ hr htok => ?_
  simp only [Option.some.injEq] at hy; subst hy
  have hid := cons_awaiting hs ha κ _ rfl e he ρ hr htok
  have hm := (awaiting_mem ha).1
  have : e = (id, c) := by
    have h1 := get_of_mem hs he; have h2 := get_of_mem hs hm
    rw [hid] at h1; obtain ⟨e1, e2⟩ := e; simp only at hid h1; subst hid; rw [h1] at h2; rw [h2]
  subst this
  exact hc ρ hr htok

theorem emit_onStateRead {s : State H} (hs : Live s) {t : Token} {id : ChannelId} {c : Channel H}
    (ha : s.awaiting t = some (id, c)) (reset : Bool) (stored : Option ChannelState) :
    Emit s (some (t, .read)) (s.onStateRead id c reset stored) := by
  unfold State.onStateRead; dsimp only
  split
  · exact emit_send (nextPre_awaiting hs ha .read { c with running := none, stored } (.inr rfl)) _ _ _
  · exact emit_send (nextPre_awaiting hs ha .read { c with running := none, stored } (.inr rfl)) _ _ _

theorem emit_onAnswer {s : State H} (hs : Live s) {t : Token} {id : ChannelId} {c : Channel H}
    (ha : s.awaiting t = some (id, c)) (κ : Cls) (req : Request) (basis : Option ChannelState) (f : Nat)
    (a : Answer H) : Emit s (some (t, κ)) (s.onAnswer id c req basis f a) := by
  have P : ∀ (c' : Channel H), c'.viewTimer = c.viewTimer → NextPre s (some (t, κ)) id c' :=
    fun c' hv => nextPre_awaiting hs ha κ c' (.inr hv)
  have Pn : ∀ (c' : Channel H), c'.viewTimer = none → NextPre s (some (t, κ)) id c' :=
    fun c' hv => nextPre_awaiting hs ha κ c' (.inl hv)
  unfold State.onAnswer State.exclude
  dsimp only
  split
  · split
    · rename_i hlt
      refine emit_commit (P _ ?_) _ _ ?_ ?_
      · rfl
      · rfl
      · exact fun _ => by simpa [differencePlan] using hlt
    · exact emit_next (P _ rfl) (.inl rfl) (fun ρ y h => by simp at h)
  · refine emit_commit (P _ ?_) _ _ ?_ ?_
    · rfl
    · rfl
    · simp [AfterOk]
  · refine emit_commit (P _ ?_) _ _ ?_ ?_
    · rfl
    · rfl
    · simp [AfterOk]
  · exact emit_next (Pn _ rfl) (.inl rfl) (fun ρ y h => by simp at h)
  · exact emit_next (Pn _ rfl) (.inl rfl) (fun ρ y h => by simp at h)
  · split
    · exact emit_next (P _ rfl) (.inl rfl) (fun ρ y h => by simp at h)
    · exact emit_retry (P _ rfl) _ _ _

theorem emit_onCommitted {s : State H} (hs : Live s) {t : Token} {id : ChannelId} {c : Channel H}
    (ha : s.awaiting t = some (id, c)) (κ : Cls) (planned : ChannelState) (after : After) (result : CommitResult) :
    Emit s (some (t, κ)) (s.onCommitted id c planned after result) := by
  have P : ∀ (c' : Channel H), c'.viewTimer = c.viewTimer → NextPre s (some (t, κ)) id c' :=
    fun c' hv => nextPre_awaiting hs ha κ c' (.inr hv)
  unfold State.onCommitted
  dsimp only
  split
  · exact emit_next (P _ rfl) (.inl rfl) (fun ρ y h => by simp at h)
  · exact emit_next (P _ rfl) (.inl rfl) (fun ρ y h => by simp at h)
  · exact emit_next (P _ rfl) (.inl rfl) (fun ρ y h => by simp at h)
  · rw [settle_set]
    have hc := settle_channels s id
    have hn := emit_next (s := (s.settle id).state) (c := { c with running := none, stored := some planned })
      ⟨(liveR_settle hs id).1, by
        have := (P { c with running := none, stored := some planned } rfl).view
        unfold State.get at this ⊢; rw [hc.1]; exact this, fun y hy e he ρ hr htok => by
        rw [hc.1] at he; exact (P c rfl).cons y hy e he ρ hr htok⟩ (.inl rfl) (fun ρ y h => by simp at h)
    have hn' := emit_base hn hc.1 hc.2
    refine emit_congr hn' ?_ ?_ ?_ ?_
    · show ((((s.settle id).state.set id _).next id _).state).channels = _
      rw [next_set]
    · rw [items_andThen]
      rw [show ∀ (r : Stepped H) (st : State H), items { r with state := st } = items r from fun _ _ => rfl,
        settle_items, List.nil_append]
      show items (((s.settle id).state.set id _).next id _) = _
      rw [next_set]
    · intro t ch h
      simp only [Stepped.andThen, Array.mem_append] at h
      rcases h with h | h
      · exact absurd h (settle_noRead s id t ch)
      · have h' : Effect.readState t ch ∈ (((s.settle id).state.set id
            { c with running := none, stored := some planned }).next id _).effects := h
        rw [next_set] at h'; exact h'
    · intro t p h
      simp only [Stepped.andThen, Array.mem_append] at h
      rcases h with h | h
      · exact absurd h (settle_noCommit s id t p)
      · have h' : Effect.commit t p ∈ (((s.settle id).state.set id
            { c with running := none, stored := some planned }).next id _).effects := h
        rw [next_set] at h'; exact h'
  · exact emit_next (P _ rfl) (.inl rfl) (fun ρ y h => by simp at h)
  · exact emit_next (P _ rfl) (.inl rfl) (fun ρ y h => by simp at h)

theorem emit_onTimerFired {s : State H} (hs : Live s) {t : Token} {id : ChannelId} {c : Channel H}
    (ha : s.awaiting t = some (id, c)) (pre : ∀ e ∈ s.channels, e.2.awaits t = true → Matches e.2 (t, .timer)) :
    Emit s (some (t, .timer)) (s.onTimerFired id c t) := by
  obtain ⟨hm, haw⟩ := awaiting_mem ha
  have hg := get_of_mem hs hm
  have hmatch := pre _ hm haw
  unfold State.onTimerFired
  split
  · rename_i token request basis failures hrun
    split
    · split
      · exact emit_next (nextPre_awaiting hs ha .timer _ (.inr rfl)) (.inl rfl) (fun ρ y h => by simp at h)
      · exact emit_send (nextPre_awaiting hs ha .timer c (.inr rfl)) _ _ _
    · rename_i hne
      refine emit_ignored hs ha .timer fun ρ h htok => hne ?_
      rw [hrun] at h; simp only [Option.some.injEq] at h; subst h
      simpa [Running.token] using htok
  · rename_i hnr
    have hview : c.viewTimer = some t := by
      rcases hmatch with ⟨ρ, h1, h2, h3⟩ | ⟨h1, _⟩
      · exfalso
        cases ρ with
        | retry tk r b f => exact hnr tk r b f h1
        | _ => simp [Running.cls] at h3
      · exact h1
    have hrt : ∀ ρ, c.running = some ρ → ρ.token ≠ t := by
      intro ρ h htok
      exact hs.own _ hm ρ h (by rw [hview, htok])
    rw [if_pos (by simp [hview])]
    dsimp only
    split
    · rename_i hidle
      have hidle' : c.running = none := by simpa [Channel.idle] using hidle
      exact emit_next (nextPre_awaiting hs ha .timer _ (.inl rfl)) (.inl hidle') (fun ρ y h => by simp [hidle'] at h)
    · refine emit_set hs ⟨.inr (by rw [hg]), .inl rfl⟩ (cons_awaiting hs ha .timer) ?_
      intro ρ y h hy
      simp only [Option.some.injEq] at hy; subst hy
      exact hrt ρ h

theorem emit_askReset {s : State H} (hs : Live s) (id : ChannelId) : Emit s none (s.askReset id) := by
  unfold State.askReset; dsimp only
  split
  · exact emit_none hs (fun y hy => by cases hy)
  · exact emit_next (k := none) ⟨hs, .inr rfl, cons_none s id⟩ (.inr rfl) (fun ρ y h hy => by cases hy)

theorem preserves_askReset {s : State H} (hs : Live s) (id : ChannelId) : Preserves s (s.askReset id) := by
  unfold State.askReset; dsimp only
  split
  · intro e he; exact ⟨e, he, rfl, fun ρ h => h, fun t h => h⟩
  · exact preserves_next hs rfl rfl

theorem emit_onResetAsked {s : State H} (hs : Live s) (ids : List ChannelId) (fromAccount : Bool) :
    Emit s none (s.onResetAsked ids fromAccount) := by
  have hfold : ∀ (l : List ChannelId) (acc : Stepped H), Emit s none acc → LiveR s acc →
      Emit s none (l.foldl (fun acc id => acc.andThen (·.askReset id)) acc) ∧
        LiveR s (l.foldl (fun acc id => acc.andThen (·.askReset id)) acc) := by
    intro l; induction l with
    | nil => intro acc h l; exact ⟨h, l⟩
    | cons x xs ih =>
      intro acc h l
      exact ih _ (emit_andThen h l.2 (emit_askReset l.1 x) (preserves_askReset l.1 x))
        (liveR_andThen l (liveR_askReset l.1 x))
  have h0 : ∀ aa : List ChannelId, Emit s none (Stepped.none ({ s with accountAsked := aa } : State H)) ∧
      LiveR s (Stepped.none ({ s with accountAsked := aa } : State H)) :=
    fun aa => ⟨emit_base (emit_none (k := none) (live_congr (s' := { s with accountAsked := aa }) hs rfl rfl)
      (fun y hy => by cases hy)) rfl rfl,
      live_congr hs rfl rfl, Nat.le_refl _⟩
  have hpush : ∀ (r : Stepped H), Emit s none r → Emit s none { r with effects := r.effects.push .resetsSettled } :=
    fun r h => emit_congr h rfl (by simp [items, Effect.item?]) (fun t ch h' => by
      rw [Array.mem_push] at h'; rcases h' with h' | h'
      · exact h'
      · cases h') (fun t p h' => by
      rw [Array.mem_push] at h'; rcases h' with h' | h'
      · exact h'
      · cases h')
  simp only [State.onResetAsked]
  by_cases hb : (fromAccount && (s.accountAsked ++ (if fromAccount then ids.eraseDups.filter (fun id => !(s.get id).excluded)
      else [])).eraseDups.isEmpty) = true
  · simp only [hb, ↓reduceIte]; exact hpush _ (hfold _ _ (h0 _).1 (h0 _).2).1
  · simp only [hb, ↓reduceIte]; exact (hfold _ _ (h0 _).1 (h0 _).2).1

theorem emit_onPushed {s : State H} (hs : Live s) (group : ChannelGroup H) (source : H) :
    Emit s none (s.onPushed group source) := by
  unfold State.onPushed
  dsimp only
  have P : ∀ (c' : Channel H), c'.viewTimer = (s.get group.channel).viewTimer →
      c'.running = (s.get group.channel).running → Emit s none (s.next group.channel c') :=
    fun c' hv hr => emit_next ⟨hs, .inr hv, cons_none s _⟩ (.inr hr) (fun ρ y h hy => by cases hy)
  cases group with
  | updates ch stored reachable records =>
    dsimp only
    split <;> exact P _ rfl rfl
  | tooLong ch stored reachable pts =>
    dsimp only
    split <;> exact P _ rfl rfl

theorem emit_step {s : State H} (hs : Live s) (i : Input H) (pre : Pre s i) : Emit s i.item? (s.step i) := by
  have Pg : ∀ id (c' : Channel H), c'.viewTimer = (s.get id).viewTimer → c'.running = (s.get id).running →
      Emit s none (s.next id c') :=
    fun id c' hv hr => emit_next ⟨hs, .inr hv, cons_none s _⟩ (.inr hr) (fun ρ y h hy => by cases hy)
  have none0 : Emit s none (Stepped.none s) := emit_none hs (fun y hy => by cases hy)
  cases i with
  | pushed group source => exact emit_onPushed hs group source
  | resetAsked ids fromAccount => exact emit_onResetAsked hs ids fromAccount
  | sighted id =>
    simp only [State.step, State.onSighted, Input.item?]
    split
    · exact Pg id _ rfl rfl
    · exact none0
  | watched id =>
    simp only [State.step, Input.item?]
    split
    · simp only [State.onWatched]
      split
      · rename_i h
        have hidle : (s.get id).running = none := by
          simp only [Bool.and_eq_true, beq_iff_eq, Channel.idle, Option.isNone_iff_eq_none] at h; exact h.2
        exact emit_viewTimer (c := { s.get id with watchers := (s.get id).watchers + 1 }) ⟨hs, .inr rfl, cons_none s id⟩
          hidle _
      · exact emit_set hs ⟨.inr rfl, .inr rfl⟩ (cons_none s id) (fun ρ y h hy => by cases hy)
    · exact none0
  | unwatched id =>
    simp only [State.step, Input.item?]
    split
    · simp only [State.onUnwatched]
      refine emit_set hs ⟨.inr rfl, ?_⟩ (cons_none s id) (fun ρ y h hy => by cases hy)
      split
      · exact .inl rfl
      · exact .inr rfl
    · exact none0
  | opened id =>
    simp only [State.step, Input.item?]
    split
    · simp only [State.onOpened]; exact Pg id _ rfl rfl
    · exact none0
  | storeChanged id st =>
    simp only [State.step, State.onStoreChanged, Input.item?]
    split
    · exact none0
    · exact Pg id _ rfl rfl
  | stateRead t st =>
    simp only [State.step, Input.item?]
    split
    · rename_i id c ha
      obtain ⟨hm, haw⟩ := awaiting_mem ha
      have hmatch := pre (t, .read) rfl _ hm haw
      split
      · rename_i token reset hrun
        split
        · rename_i heq
          have : token = t := by simpa using heq
          subst this
          exact emit_onStateRead hs ha _ _
        · rename_i hne
          refine emit_ignored hs ha .read fun ρ h htok => hne ?_
          rw [hrun] at h; simp only [Option.some.injEq] at h; subst h
          simpa [Running.token] using htok
      · rename_i hnr
        refine emit_ignored hs ha .read fun ρ h htok => ?_
        rcases hmatch with ⟨ρ', h1, h2, h3⟩ | ⟨_, h2⟩
        · rw [h1] at h; simp only [Option.some.injEq] at h; subst h
          cases ρ' with
          | read tk r => exact hnr tk r h1
          | _ => simp [Running.cls] at h3
        · cases h2
    · exact emit_none hs (none_of_unawaited fun y hy => by
        simp only [Option.some.injEq] at hy; subst hy; exact unawaited_of_none ‹_›)
  | answered t req a =>
    simp only [State.step, Input.item?]
    split
    · rename_i id c ha
      obtain ⟨hm, haw⟩ := awaiting_mem ha
      have hmatch := pre (t, .req req) rfl _ hm haw
      split
      · rename_i token request basis f hrun
        split
        · exact emit_onAnswer hs ha _ _ _ _ _
        · rename_i hne
          refine emit_ignored hs ha (.req req) fun ρ h htok => hne ?_
          rw [hrun] at h; simp only [Option.some.injEq] at h; subst h
          rcases hmatch with ⟨ρ', h1, h2, h3⟩ | ⟨_, h2⟩
          · rw [hrun] at h1; simp only [Option.some.injEq] at h1; subst h1
            simp [Running.cls, Running.token] at h2 h3 ⊢; exact ⟨h2, h3⟩
          · cases h2
      · rename_i hnr
        refine emit_ignored hs ha (.req req) fun ρ h htok => ?_
        rcases hmatch with ⟨ρ', h1, h2, h3⟩ | ⟨_, h2⟩
        · rw [h1] at h; simp only [Option.some.injEq] at h; subst h
          cases ρ' with
          | request tk r b f => exact hnr tk r b f h1
          | _ => simp [Running.cls] at h3
        · cases h2
    · exact emit_none hs (none_of_unawaited fun y hy => by
        simp only [Option.some.injEq] at hy; subst hy; exact unawaited_of_none ‹_›)
  | committed t r =>
    simp only [State.step, Input.item?]
    split
    · rename_i id c ha
      obtain ⟨hm, haw⟩ := awaiting_mem ha
      have hmatch := pre (t, .commit) rfl _ hm haw
      split
      · rename_i token planned after hrun
        split
        · exact emit_onCommitted hs ha _ _ _ _
        · rename_i hne
          refine emit_ignored hs ha .commit fun ρ h htok => hne ?_
          rw [hrun] at h; simp only [Option.some.injEq] at h; subst h
          simpa [Running.token] using htok
      · rename_i hnr
        refine emit_ignored hs ha .commit fun ρ h htok => ?_
        rcases hmatch with ⟨ρ', h1, h2, h3⟩ | ⟨_, h2⟩
        · rw [h1] at h; simp only [Option.some.injEq] at h; subst h
          cases ρ' with
          | commit tk p a => exact hnr tk p a h1
          | _ => simp [Running.cls] at h3
        · cases h2
    · exact emit_none hs (none_of_unawaited fun y hy => by
        simp only [Option.some.injEq] at hy; subst hy; exact unawaited_of_none ‹_›)
  | timerFired t =>
    simp only [State.step, Input.item?]
    split
    · rename_i id c ha
      exact emit_onTimerFired hs ha (fun e he h => pre (t, .timer) rfl e he h)
    · exact emit_none hs (none_of_unawaited fun y hy => by
        simp only [Option.some.injEq] at hy; subst hy; exact unawaited_of_none ‹_›)

end SyncCore.Channels
