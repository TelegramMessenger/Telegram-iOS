import Proofs.Channels.Live

/-! The views a channel counts (M3 Task 4): only `watched` and `unwatched` change them (`watch_step`). The world reads
this to know that a world no view watches starts no view timer. -/

namespace SyncCore.Channels

variable {H : Type}

/-- Every channel counts the views it counted before. -/
def WatchSame (s : State H) (r : Stepped H) : Prop :=
  r.state.policy = s.policy ∧ ∀ x, (r.state.get x).watchers = (s.get x).watchers

theorem lookup_filter_ne' {l : List (ChannelId × Channel H)} {id x : ChannelId} (h : x ≠ id) :
    (l.filter (·.1 != id)).lookup x = l.lookup x := by
  induction l with
  | nil => rfl
  | cons y rest ih =>
    obtain ⟨k, v⟩ := y
    by_cases hk : k = id
    · subst hk
      have hne : (x == k) = false := by simpa using h
      simp [List.filter_cons, List.lookup, hne, ih]
    · have hkx : (k != id) = true := by simpa using hk
      simp only [List.filter_cons, hkx, ↓reduceIte, List.lookup]
      split <;> simp_all

theorem get_set (s : State H) (id : ChannelId) (c : Channel H) (x : ChannelId) :
    (s.set id c).get x = if x = id then c else s.get x := by
  unfold State.set State.get
  by_cases h : x = id
  · subst h; simp [List.lookup]
  · have hne : (x == id) = false := by simpa using h
    simp only [List.lookup, hne, h, ↓reduceIte]
    rw [lookup_filter_ne' h]

theorem watch_none (s : State H) : WatchSame s (Stepped.none s) := ⟨rfl, fun _ => rfl⟩

theorem watch_set (s : State H) {id : ChannelId} {c : Channel H} (n : Nat) (hc : c.watchers = (s.get id).watchers) :
    ∀ x, ((({ s with nextToken := n } : State H).set id c).get x).watchers = (s.get x).watchers := by
  intro x
  rw [get_set]
  split
  · rename_i h; subst h; exact hc
  · rfl

theorem watch_andThen {s : State H} {r : Stepped H} {next : State H → Stepped H} (h1 : WatchSame s r)
    (h2 : WatchSame r.state (next r.state)) : WatchSame s (r.andThen next) :=
  ⟨h2.1.trans h1.1, fun x => (h2.2 x).trans (h1.2 x)⟩

theorem watch_run (s : State H) {id : ChannelId} {c : Channel H} {running : Token → Running}
    {effect : Token → Effect H} (hc : c.watchers = (s.get id).watchers) : WatchSame s (s.run id c running effect) :=
  ⟨rfl, watch_set s _ hc⟩

theorem watch_settle (s : State H) (id : ChannelId) : WatchSame s (s.settle id) := by
  unfold State.settle; split <;> exact ⟨rfl, fun _ => rfl⟩

theorem watch_viewTimer (s : State H) {id : ChannelId} {c : Channel H} (hc : c.watchers = (s.get id).watchers)
    (m : Nat) : WatchSame s (s.viewTimer id c m) := by
  unfold State.viewTimer; split
  · exact ⟨rfl, watch_set s _ hc⟩
  · exact ⟨rfl, watch_set s s.nextToken hc⟩

theorem watch_pollOrWait (s : State H) {id : ChannelId} {c : Channel H} (hc : c.watchers = (s.get id).watchers) :
    WatchSame s (s.pollOrWait id c) := by
  unfold State.pollOrWait State.poll; split
  · exact watch_run s hc
  · exact watch_viewTimer s (c := { c with wantPoll := false, viewWant := false }) hc _

theorem watch_sequenceHeld (s : State H) {id : ChannelId} {c : Channel H} (hc : c.watchers = (s.get id).watchers) :
    WatchSame s (s.sequenceHeld id c) := by
  unfold State.sequenceHeld; split
  · exact watch_pollOrWait s hc
  · dsimp only; split
    · exact watch_pollOrWait s hc
    · unfold State.commit; exact watch_run s hc

theorem watch_next (s : State H) {id : ChannelId} {c : Channel H} (hc : c.watchers = (s.get id).watchers) :
    WatchSame s (s.next id c) := by
  unfold State.next
  split
  · exact ⟨rfl, watch_set s s.nextToken hc⟩
  split
  · refine ⟨(watch_settle _ id).1, fun x => ?_⟩
    rw [(watch_settle _ id).2 x]
    exact watch_set s (c := { c with held := #[], sources := #[], wantPoll := false, wantReset := false }) s.nextToken
      hc x
  split
  · unfold State.reset; exact watch_run s hc
  split
  · exact watch_sequenceHeld s hc
  · exact watch_pollOrWait s hc

theorem watch_onAnswer (s : State H) {id : ChannelId} {c : Channel H} (hc : c.watchers = (s.get id).watchers)
    (req : Request) (b : Option ChannelState) (f : Nat) (a : Answer H) : WatchSame s (s.onAnswer id c req b f a) := by
  unfold State.onAnswer State.exclude State.commit State.retry
  dsimp only
  split
  · split
    · exact watch_run s hc
    · exact watch_next s hc
  · exact watch_run s hc
  · exact watch_run s hc
  · exact watch_next s hc
  · exact watch_next s hc
  · split
    · exact watch_next s hc
    · exact watch_run s hc

theorem watch_onCommitted (s : State H) {id : ChannelId} {c : Channel H} (hc : c.watchers = (s.get id).watchers)
    (planned : ChannelState) (after : After) (result : CommitResult) :
    WatchSame s (s.onCommitted id c planned after result) := by
  unfold State.onCommitted
  dsimp only
  split
  any_goals exact watch_next s hc
  rw [settle_set]
  have hn := watch_next (s.settle id).state (c := { c with running := none, stored := some planned }) (by
    have := (watch_settle s id).2 id; rw [this]; exact hc)
  refine ⟨?_, fun x => ?_⟩
  · show ((((s.settle id).state.set id _).next id _).state).policy = _
    rw [next_set]; exact hn.1.trans (watch_settle s id).1
  · show ((((s.settle id).state.set id _).next id _).state.get x).watchers = _
    rw [next_set, hn.2 x]
    exact (watch_settle s id).2 x

theorem watch_onTimerFired (s : State H) {id : ChannelId} {c : Channel H} (hc : c.watchers = (s.get id).watchers)
    (t : Token) : WatchSame s (s.onTimerFired id c t) := by
  unfold State.onTimerFired State.send
  split
  · split
    · split
      · exact watch_next s hc
      · exact watch_run s hc
    · exact watch_none s
  · split
    · dsimp only; split
      · exact watch_next s hc
      · exact ⟨rfl, watch_set s s.nextToken hc⟩
    · exact watch_none s

theorem watch_askReset (s : State H) (id : ChannelId) : WatchSame s (s.askReset id) := by
  unfold State.askReset; dsimp only; split
  · exact watch_none s
  · exact watch_next s rfl

theorem watch_onResetAsked (s : State H) (ids : List ChannelId) (fromAccount : Bool) :
    WatchSame s (s.onResetAsked ids fromAccount) := by
  have hfold : ∀ (l : List ChannelId) (acc : Stepped H), WatchSame s acc →
      WatchSame s (l.foldl (fun acc id => acc.andThen (·.askReset id)) acc) := by
    intro l; induction l with
    | nil => intro acc h; exact h
    | cons x xs ih => intro acc h; exact ih _ (watch_andThen h (watch_askReset _ x))
  simp only [State.onResetAsked]
  by_cases hb : (fromAccount && (s.accountAsked ++ (if fromAccount then ids.eraseDups.filter (fun id => !(s.get id).excluded)
      else [])).eraseDups.isEmpty) = true
  · simp only [hb, ↓reduceIte]
    have := hfold ids.eraseDups (Stepped.none ({ s with accountAsked := (s.accountAsked ++
      (if fromAccount then ids.eraseDups.filter (fun id => !(s.get id).excluded) else [])).eraseDups } : State H))
      ⟨rfl, fun _ => rfl⟩
    exact ⟨this.1, this.2⟩
  · simp only [hb, ↓reduceIte]
    exact hfold _ _ ⟨rfl, fun _ => rfl⟩

/-- Only a view's watch or unwatch changes what a channel counts. -/
theorem watch_step {s : State H} (hs : Live s) (i : Input H) (hw : ∀ id, i ≠ .watched id)
    (hu : ∀ id, i ≠ .unwatched id) : WatchSame s (s.step i) := by
  have entry : ∀ t id c, s.awaiting t = some (id, c) → c.watchers = (s.get id).watchers := by
    intro t id c h
    rw [get_of_mem hs (awaiting_mem h).1]
  cases i with
  | pushed group source =>
    cases group <;> simp only [State.step, State.onPushed] <;> split <;> exact watch_next s rfl
  | resetAsked ids fromAccount => exact watch_onResetAsked s ids fromAccount
  | sighted id =>
    simp only [State.step, State.onSighted]; split
    · exact watch_next s rfl
    · exact watch_none s
  | watched id => exact absurd rfl (hw id)
  | unwatched id => exact absurd rfl (hu id)
  | opened id =>
    simp only [State.step]; split
    · exact watch_next s rfl
    · exact watch_none s
  | storeChanged id st =>
    simp only [State.step, State.onStoreChanged]; split
    · exact watch_none s
    · exact watch_next s rfl
  | stateRead t st =>
    simp only [State.step]; split
    · rename_i id c ha
      split
      · split
        · unfold State.onStateRead State.send; dsimp only; split <;> exact watch_run s (entry t id c ha)
        · exact watch_none s
      · exact watch_none s
    · exact watch_none s
  | answered t req a =>
    simp only [State.step]; split
    · rename_i id c ha
      split
      · split
        · exact watch_onAnswer s (entry t id c ha) _ _ _ _
        · exact watch_none s
      · exact watch_none s
    · exact watch_none s
  | committed t r =>
    simp only [State.step]; split
    · rename_i id c ha
      split
      · split
        · exact watch_onCommitted s (entry t id c ha) _ _ _
        · exact watch_none s
      · exact watch_none s
    · exact watch_none s
  | timerFired t =>
    simp only [State.step]; split
    · rename_i id c ha
      exact watch_onTimerFired s (entry t id c ha) t
    · exact watch_none s

/-- A view watches the channel: it counts one more. -/
theorem watch_watched (s : State H) (hp : s.policy.kind = .mainApp) (id : ChannelId) :
    (s.step (.watched id)).state.policy = s.policy ∧ ∀ x,
      ((s.step (.watched id)).state.get x).watchers = (s.get x).watchers + if x = id then 1 else 0 := by
  have hk : (s.policy.kind == .mainApp) = true := by simp [hp]
  simp only [State.step, hk, ↓reduceIte, State.onWatched]
  have key : ∀ (c' : Channel H) (n : Nat), c'.watchers = (s.get id).watchers + 1 → ∀ x,
      ((({ s with nextToken := n } : State H).set id c').get x).watchers =
        (s.get x).watchers + if x = id then 1 else 0 := by
    intro c' n hc' x; rw [get_set]; split
    · rename_i h; subst h; simp [hc']
    · rename_i h; simp only [h, ↓reduceIte, Nat.add_zero]; rfl
  split
  · unfold State.viewTimer; split
    · exact ⟨rfl, key _ _ rfl⟩
    · exact ⟨rfl, key _ s.nextToken rfl⟩
  · exact ⟨rfl, key _ s.nextToken rfl⟩

/-- A view stops watching the channel: it counts one fewer. -/
theorem watch_unwatched (s : State H) (hp : s.policy.kind = .mainApp) (id : ChannelId) :
    (s.step (.unwatched id)).state.policy = s.policy ∧ ∀ x,
      ((s.step (.unwatched id)).state.get x).watchers = (s.get x).watchers - if x = id then 1 else 0 := by
  have hk : (s.policy.kind == .mainApp) = true := by simp [hp]
  simp only [State.step, hk, ↓reduceIte, State.onUnwatched, Stepped.none]
  refine ⟨rfl, fun x => ?_⟩
  rw [get_set]; split
  · rename_i h; subst h; simp
  · rename_i h; simp [h]

end SyncCore.Channels
