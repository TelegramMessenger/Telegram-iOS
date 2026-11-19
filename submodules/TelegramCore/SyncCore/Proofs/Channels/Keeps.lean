import Proofs.Channels.Watch
import Proofs.Channels.Emit

/-! A step keeps every busy channel's running stage, but the one its input carries the token of (`keeps_step`): only
the channel that awaits the input moves on, and an idle one may start. The world reads this to know that a commit on
its way is still run by its channel. -/

namespace SyncCore.Channels

variable {H : Type}

/-- Every running stage the input does not answer is still run by its channel. -/
def Keeps (s : State H) (k : Option (Token × Cls)) (r : Stepped H) : Prop :=
  ∀ e ∈ s.channels, ∀ ρ, e.2.running = some ρ → (∀ y, k = some y → y.1 ≠ ρ.token) →
    ∃ e' ∈ r.state.channels, e'.1 = e.1 ∧ e'.2.running = some ρ

/-- The entry for `id` keeps its running stage unless the input answers it. -/
def KeepRun (s : State H) (k : Option (Token × Cls)) (id : ChannelId) (c : Channel H) : Prop :=
  ∀ ρ, (s.get id).running = some ρ → (∀ y, k = some y → y.1 ≠ ρ.token) → c.running = some ρ

/-- The entry for `id` was idle, or ran the stage the input answers. -/
def FreeRun (s : State H) (k : Option (Token × Cls)) (id : ChannelId) : Prop :=
  ∀ ρ, (s.get id).running = some ρ → ∃ y, k = some y ∧ y.1 = ρ.token

theorem keeps_set {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} {n : Nat}
    {r : Stepped H} (hr : r.state.channels = (({ s with nextToken := n } : State H).set id c).channels)
    (hk : KeepRun s k id c) : Keeps s k r := by
  intro e he ρ hρ hne
  by_cases hid : e.1 = id
  · have hg : s.get id = e.2 := by
      have := get_of_mem hs (show (e.1, e.2) ∈ s.channels from he); rw [hid] at this; exact this
    exact ⟨(id, c), by rw [hr]; simp [State.set], hid.symm, hk ρ (hg ▸ hρ) hne⟩
  · exact ⟨e, by rw [hr]; simp [State.set, he, hid], rfl, hρ⟩

theorem keepRun_free {s : State H} {k : Option (Token × Cls)} {id : ChannelId} (c : Channel H) (h : FreeRun s k id) :
    KeepRun s k id c := by
  intro ρ hρ hne
  obtain ⟨y, hy, ht⟩ := h ρ hρ
  exact absurd ht (hne y hy)

theorem keeps_none (s : State H) (k : Option (Token × Cls)) : Keeps s k (Stepped.none s) :=
  fun e he ρ h _ => ⟨e, he, rfl, h⟩

theorem keeps_andThen {s : State H} {k : Option (Token × Cls)} {r : Stepped H} {next : State H → Stepped H}
    (h1 : Keeps s k r) (h2 : Keeps r.state none (next r.state)) : Keeps s k (r.andThen next) := by
  intro e he ρ hρ hne
  obtain ⟨e1, he1, hid1, hr1⟩ := h1 e he ρ hρ hne
  obtain ⟨e', he', hid', hr'⟩ := h2 e1 he1 ρ hr1 (fun y hy => by cases hy)
  exact ⟨e', he', hid'.trans hid1, hr'⟩

theorem keeps_run {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    {running : Token → Running} {effect : Token → Effect H} (h : FreeRun s k id) :
    Keeps s k (s.run id c running effect) :=
  keeps_set hs rfl (keepRun_free _ h)

theorem keeps_settle (s : State H) (id : ChannelId) : Keeps s none (s.settle id) := by
  intro e he ρ hρ _; exact ⟨e, by rw [(settle_channels s id).1]; exact he, rfl, hρ⟩

theorem keeps_viewTimer {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    (hk : KeepRun s k id c) (m : Nat) : Keeps s k (s.viewTimer id c m) := by
  unfold State.viewTimer; split
  · exact keeps_set hs rfl hk
  · exact keeps_set (n := s.nextToken) hs rfl hk

theorem keepRun_idle {s : State H} {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H} (hk : KeepRun s k id c)
    (hidle : c.running = none) : FreeRun s k id := by
  intro ρ hρ
  by_cases h : ∃ y, k = some y ∧ y.1 = ρ.token
  · exact h
  · exfalso
    have := hk ρ hρ (fun y hy heq => h ⟨y, hy, heq⟩)
    rw [hidle] at this; cases this

theorem keeps_pollOrWait {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    (hk : KeepRun s k id c) (hidle : c.running = none) : Keeps s k (s.pollOrWait id c) := by
  have hf := keepRun_idle hk hidle
  unfold State.pollOrWait; split
  · exact keeps_run hs hf
  · exact keeps_viewTimer hs (keepRun_free _ hf) _

theorem keeps_sequenceHeld {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    (hk : KeepRun s k id c) (hidle : c.running = none) : Keeps s k (s.sequenceHeld id c) := by
  have hf := keepRun_idle hk hidle
  unfold State.sequenceHeld; split
  · exact keeps_pollOrWait hs (keepRun_free _ hf) hidle
  · dsimp only; split
    · exact keeps_pollOrWait hs (keepRun_free _ hf) hidle
    · unfold State.commit; exact keeps_run hs hf

theorem keeps_next {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    (hk : KeepRun s k id c) : Keeps s k (s.next id c) := by
  unfold State.next
  split
  · exact keeps_set (n := s.nextToken) hs rfl hk
  · rename_i hidle
    have hidle' : c.running = none := by simpa [Channel.idle] using hidle
    have hf := keepRun_idle hk hidle'
    split
    · exact keeps_set (n := s.nextToken) hs (settle_channels _ id).1 (keepRun_free _ hf)
    split
    · unfold State.reset; exact keeps_run hs hf
    split
    · exact keeps_sequenceHeld hs hk hidle'
    · exact keeps_pollOrWait hs hk hidle'

theorem keeps_settleK (s : State H) (k : Option (Token × Cls)) (id : ChannelId) : Keeps s k (s.settle id) := by
  intro e he ρ hρ _; exact ⟨e, by rw [(settle_channels s id).1]; exact he, rfl, hρ⟩

/-- The channel that awaits the input runs the stage the input answers. -/
theorem free_awaiting {s : State H} (hs : Live s) {t : Token} {id : ChannelId} {c : Channel H}
    (ha : s.awaiting t = some (id, c)) (κ : Cls) (hrun : ∀ ρ, c.running = some ρ → ρ.token = t) :
    FreeRun s (some (t, κ)) id := by
  intro ρ hρ
  rw [get_of_mem hs (awaiting_mem ha).1] at hρ
  exact ⟨(t, κ), rfl, (hrun ρ hρ).symm⟩

theorem keeps_onAnswer {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    (hf : FreeRun s k id) (req : Request) (b : Option ChannelState) (f : Nat) (a : Answer H) :
    Keeps s k (s.onAnswer id c req b f a) := by
  unfold State.onAnswer State.exclude State.commit State.retry
  dsimp only
  split
  · split
    · exact keeps_run hs hf
    · exact keeps_next hs (keepRun_free _ hf)
  · exact keeps_run hs hf
  · exact keeps_run hs hf
  · exact keeps_next hs (keepRun_free _ hf)
  · exact keeps_next hs (keepRun_free _ hf)
  · split
    · exact keeps_next hs (keepRun_free _ hf)
    · exact keeps_run hs hf

theorem keeps_onCommitted {s : State H} (hs : Live s) {k : Option (Token × Cls)} {id : ChannelId} {c : Channel H}
    (hf : FreeRun s k id) (planned : ChannelState) (after : After) (result : CommitResult) :
    Keeps s k (s.onCommitted id c planned after result) := by
  unfold State.onCommitted
  dsimp only
  split
  any_goals exact keeps_next hs (keepRun_free _ hf)
  rw [settle_set]
  have hc := settle_channels s id
  have hst := (liveR_settle hs id).1
  have hf' : FreeRun (s.settle id).state k id := by
    intro ρ hρ; unfold State.get at hρ; rw [hc.1] at hρ; exact hf ρ hρ
  have hn := keeps_next (c := { c with running := none, stored := some planned }) hst (keepRun_free _ hf')
  intro e he ρ hρ hne
  obtain ⟨e1, he1, hid1, hr1⟩ := keeps_settleK s k id e he ρ hρ hne
  obtain ⟨e', he', hid', hr'⟩ := hn e1 he1 ρ hr1 hne
  refine ⟨e', ?_, hid'.trans hid1, hr'⟩
  show e' ∈ ((((s.settle id).state.set id _).next id _).state).channels
  rw [next_set]; exact he'

theorem keeps_askReset {s : State H} (hs : Live s) (id : ChannelId) : Keeps s none (s.askReset id) := by
  unfold State.askReset; dsimp only; split
  · exact keeps_none s none
  · exact keeps_next hs (fun ρ h _ => h)

theorem keeps_onResetAsked {s : State H} (hs : Live s) (ids : List ChannelId) (fromAccount : Bool) :
    Keeps s none (s.onResetAsked ids fromAccount) := by
  have hfold : ∀ (l : List ChannelId) (acc : Stepped H), Keeps s none acc → LiveR s acc →
      Keeps s none (l.foldl (fun acc id => acc.andThen (·.askReset id)) acc) ∧
        LiveR s (l.foldl (fun acc id => acc.andThen (·.askReset id)) acc) := by
    intro l; induction l with
    | nil => intro acc h l; exact ⟨h, l⟩
    | cons x xs ih =>
      intro acc h l
      exact ih _ (keeps_andThen h (keeps_askReset l.1 x)) (liveR_andThen l (liveR_askReset l.1 x))
  have h0 : ∀ aa : List ChannelId, Keeps s none (Stepped.none ({ s with accountAsked := aa } : State H)) ∧
      LiveR s (Stepped.none ({ s with accountAsked := aa } : State H)) :=
    fun aa => ⟨fun e he ρ h _ => ⟨e, he, rfl, h⟩, live_congr hs rfl rfl, Nat.le_refl _⟩
  simp only [State.onResetAsked]
  by_cases hb : (fromAccount && (s.accountAsked ++ (if fromAccount then ids.eraseDups.filter (fun id => !(s.get id).excluded)
      else [])).eraseDups.isEmpty) = true
  · simp only [hb, ↓reduceIte]
    exact (hfold _ _ (h0 _).1 (h0 _).2).1
  · simp only [hb, ↓reduceIte]
    exact (hfold _ _ (h0 _).1 (h0 _).2).1

/-- A step keeps every running stage its input does not answer. -/
theorem keeps_step {s : State H} (hs : Live s) (i : Input H) : Keeps s i.item? (s.step i) := by
  have same : ∀ id (c' : Channel H), c'.running = (s.get id).running → KeepRun s none id c' :=
    fun id c' h ρ hρ _ => h ▸ hρ
  cases i with
  | pushed group source =>
    cases group <;> simp only [State.step, State.onPushed, Input.item?] <;> split <;>
      exact keeps_next hs (same _ _ rfl)
  | resetAsked ids fromAccount => exact keeps_onResetAsked hs ids fromAccount
  | sighted id =>
    simp only [State.step, State.onSighted, Input.item?]; split
    · exact keeps_next hs (same _ _ rfl)
    · exact keeps_none s _
  | watched id =>
    simp only [State.step, Input.item?]; split
    · simp only [State.onWatched]; split
      · exact keeps_viewTimer (c := { s.get id with watchers := (s.get id).watchers + 1 }) hs (same _ _ rfl) _
      · exact keeps_set (n := s.nextToken) hs rfl (same id { s.get id with watchers := (s.get id).watchers + 1 } rfl)
    · exact keeps_none s _
  | unwatched id =>
    simp only [State.step, Input.item?]; split
    · simp only [State.onUnwatched]
      exact keeps_set (n := s.nextToken) hs rfl (fun ρ hρ _ => hρ)
    · exact keeps_none s _
  | opened id =>
    simp only [State.step, Input.item?]; split
    · simp only [State.onOpened]; exact keeps_next hs (same _ _ rfl)
    · exact keeps_none s _
  | storeChanged id st =>
    simp only [State.step, State.onStoreChanged, Input.item?]; split
    · exact keeps_none s _
    · exact keeps_next hs (same _ _ rfl)
  | stateRead t st =>
    simp only [State.step, Input.item?]; split
    · rename_i id c ha
      split
      · rename_i token reset hrun
        split
        · rename_i heq
          have : token = t := by simpa using heq
          subst this
          have hf := free_awaiting hs ha .read (fun ρ h => by rw [hrun] at h; cases h; rfl)
          unfold State.onStateRead State.send; dsimp only; split <;> exact keeps_run hs hf
        · exact keeps_none s _
      · exact keeps_none s _
    · exact keeps_none s _
  | answered t req a =>
    simp only [State.step, Input.item?]; split
    · rename_i id c ha
      split
      · rename_i token request basis f hrun
        split
        · rename_i heq
          have : token = t := by simp at heq; exact heq.1
          subst this
          exact keeps_onAnswer hs (free_awaiting hs ha _ (fun ρ h => by rw [hrun] at h; cases h; rfl)) _ _ _ _
        · exact keeps_none s _
      · exact keeps_none s _
    · exact keeps_none s _
  | committed t r =>
    simp only [State.step, Input.item?]; split
    · rename_i id c ha
      split
      · rename_i token planned after hrun
        split
        · rename_i heq
          have : token = t := by simpa using heq
          subst this
          exact keeps_onCommitted hs (free_awaiting hs ha _ (fun ρ h => by rw [hrun] at h; cases h; rfl)) _ _ _
        · exact keeps_none s _
      · exact keeps_none s _
    · exact keeps_none s _
  | timerFired t =>
    simp only [State.step, Input.item?]; split
    · rename_i id c ha
      have hg := get_of_mem hs (awaiting_mem ha).1
      unfold State.onTimerFired
      split
      · rename_i token request basis failures hrun
        split
        · rename_i heq
          have : token = t := by simpa using heq
          subst this
          split
          · exact keeps_next hs (keepRun_free _ (free_awaiting hs ha _ (fun ρ h => by rw [hrun] at h; cases h; rfl)))
          · unfold State.send
            exact keeps_run hs (free_awaiting hs ha _ (fun ρ h => by rw [hrun] at h; cases h; rfl))
        · exact keeps_none s _
      · split
        · dsimp only; split
          · rename_i hidle
            refine keeps_next hs (fun ρ hρ _ => ?_)
            rw [hg] at hρ
            have : c.running = none := by simpa [Channel.idle] using hidle
            rw [this] at hρ; cases hρ
          · exact keeps_set (n := s.nextToken) hs rfl (fun ρ hρ _ => by rw [hg] at hρ; exact hρ)
        · exact keeps_none s _
    · exact keeps_none s _

end SyncCore.Channels
